#include "fast.h"
#include "wrapper.h"
#include "novelty.h"
#include <ruby/debug.h>
#include <errno.h>
#include <poll.h>
#include <sched.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/*
 * A call the recorder has seen before, on a route and from a line it has seen before, needs nothing
 * worked out: its row is the tree, the next step, and two numbers the Ruby side already found. So
 * each sink remembers what the Ruby path wrote for each (route, call site), and the wrapper writes
 * the row for a repeat itself, without going into Ruby.
 *
 * It only ever repeats what Ruby did. Anything new goes through Ruby: a route or a call site not
 * seen in this segment, the first call of a tree, a method of an included gem, a method_missing.
 * And so does one call in every RA_FAST_BURST, so that the checks Ruby makes as it writes, for a
 * file grown large enough to rotate, still happen.
 *
 * What is remembered is good for one segment of one stream. A new segment spells out its paths and
 * its strings again, so a roll forgets them. Anything that could leave a fiber holding a handle to
 * a sink that is gone, a close, a fork, a fresh start, moves the epoch on, and a fiber whose epoch
 * is old goes through Ruby until it is told its sink again. */
/* The table starts small and doubles as it fills, so a stream pays for the calls it makes. A test
 * suite the size of Redmine's takes hundreds of thousands of routes in one segment, and a table of a
 * thousand entries sent 3 million of its 20 million calls through Ruby. Both sizes are powers of
 * two, since the table is indexed by masking. At its largest the table is 48 MB and holds 1.5
 * million calls. */
#define RA_FAST_START 1024
#define RA_FAST_MOST (1 << 21)
#define RA_FAST_BURST 512

/* 24 bytes: a suite with 270,000 routes has that many entries on each stream. */
struct fast_entry {
  uint64_t path_hash;
  uint64_t site;      /* the call site as one word, see site_of */
  uint32_t path_id;   /* 0 marks an empty entry: paths are numbered from 1 */
  int32_t  file_id;
};

int               ra_fast = 0;
ra_method        *ra_methods = NULL;
size_t            ra_methods_cap = 0;
ra_ivars         *ra_ivar_names = NULL;
int64_t           ra_fast_rows = 0;
int64_t           ra_slow_calls = 0;
static ra_novelty *g_novelty = NULL;      /* adaptive mode's gate, or NULL when every call is kept */
static VALUE      g_novelty_object = Qnil;
static size_t     g_fast_most = RA_FAST_MOST;   /* a spec lowers it, to fill a table */
static ID         id_class_id;      /* Trace.class_id */
static ID         id_keyword_id;    /* Trace.keyword_id */
static ID         id_outcome;       /* Trace.record_outcome */
static ID         id_before;        /* Trace.record_before_native */
static ID         id_tree_ended;    /* Trace.tree_ended */

/* A new segment spells out its paths and its strings again, so nothing remembered of the old holds. */
void ra_fast_forget(sink *s) {
  if (s->fast) memset(s->fast, 0, s->fast_cap * sizeof(struct fast_entry));
  s->fast_count = 0;
  if (s->names) memset(s->names, 0, RA_NAME_SLOTS * sizeof(ra_name));
}

/* What tells one method's frame from another's on a route: the method, where it is defined, and the
 * class of the object that received the call. The Ruby path asks for the same key through
 * Native::Wrapper.frame_key, so both fold a call into the route alike. It is kept to 62 bits so that Ruby
 * hands it back as the same machine integer. */
uint64_t ra_frame_key(long id, VALUE receiver) {
  VALUE klass = (RB_TYPE_P(receiver, T_CLASS) || RB_TYPE_P(receiver, T_MODULE)) ? receiver : rb_obj_class(receiver);
  uint64_t salt = ((size_t)id < ra_methods_cap) ? ra_methods[id].salt : 0;
  uint64_t key = ((uint64_t)id * 0x9E3779B97F4A7C15ULL) ^ salt ^ (NUM2ULL(rb_obj_id(klass)) * 0xC2B2AE3D27D4EB4FULL);
  return key & RA_HASH_MASK;
}

static VALUE wrapper_frame_key(VALUE self, VALUE id, VALUE receiver) {
  return ULL2NUM(ra_frame_key(NUM2LONG(id), receiver));
}

/* Told by the installer as it wraps a method: whether the method may go the fast way, and a number
 * that changes when the method is defined somewhere else, so that a redefinition is a new frame. */
/* register(id, fast, salt, hash_kw, probe): what the wrapper is to know of the method with this id. */
static VALUE wrapper_register(VALUE self, VALUE id, VALUE fast, VALUE salt, VALUE hash_kw, VALUE probe) {
  size_t at = (size_t)NUM2LONG(id);
  if (at >= ra_methods_cap) {
    size_t cap = ra_methods_cap ? ra_methods_cap : 256;
    while (cap <= at) cap *= 2;
    ra_ivars *names = ra_realloc(ra_ivar_names, cap * sizeof(ra_ivars));
    if (!names) return Qnil;
    ra_ivar_names = names;
    ra_method *grown = ra_realloc(ra_methods, cap * sizeof(ra_method));
    if (!grown) return Qnil;   /* out of memory: the method goes through Ruby, which is always right */
    memset(grown + ra_methods_cap, 0, (cap - ra_methods_cap) * sizeof(ra_method));
    ra_methods = grown;
    ra_methods_cap = cap;
  }
  ra_methods[at].fast = RTEST(fast) ? 1 : 0;
  ra_methods[at].hash_kw = RTEST(hash_kw) ? 1 : 0;
  ra_methods[at].probe = RTEST(probe) ? 1 : 0;
  ra_methods[at].salt = (uint64_t)NUM2LONG(salt);
  ra_methods[at].ivarc = 0;
  return Qnil;
}

/* watch_ivars(id, names): the ivars the method with this id writes, read back each time a call of it
 * returns, at tiers 3 and 4. Only the first RA_IVARS_MAX are kept. Asked for after register. */
static VALUE wrapper_watch_ivars(VALUE self, VALUE id, VALUE names) {
  size_t at = (size_t)NUM2LONG(id);
  Check_Type(names, T_ARRAY);
  if (at >= ra_methods_cap) return Qnil;

  long count = RARRAY_LEN(names) < RA_IVARS_MAX ? RARRAY_LEN(names) : RA_IVARS_MAX;
  for (long i = 0; i < count; i++) ra_ivar_names[at].names[i] = rb_to_id(RARRAY_AREF(names, i));
  ra_methods[at].ivarc = (uint8_t)count;
  return Qnil;
}

/* A recording is starting. It numbers its methods on from where the one before it stopped, and what
 * was known of the old ones goes: a call through an earlier recording's wrapper is sent to Ruby,
 * which finds its number in no file and records nothing. `gate` is adaptive mode's, which the wrapper asks before it does anything else for a
 * call, or nil when every call is kept. `fast` says whether the wrapper may record a call itself. */
void ra_fast_start(VALUE gate, int fast) {
  if (ra_methods) memset(ra_methods, 0, ra_methods_cap * sizeof(ra_method));
  for (size_t i = 0; i < ra_sinks_cap; i++) {
    if (ra_sinks[i] && ra_sinks[i]->names) memset(ra_sinks[i]->names, 0, RA_NAME_SLOTS * sizeof(ra_name));
  }
  ra_keep_none();
  ra_epoch++;
  g_novelty = NIL_P(gate) ? NULL : ra_novelty_of(gate);
  g_novelty_object = gate;
  ra_fast = fast;
}

/* Where a call was made from, as one word: the address of the caller's file name, which is only
 * ever compared, and the line. An address is a multiple of 8 and under 2^48, so the two fit side by
 * side when the line is under half a million. A call from further down a file than that, or from an
 * address that does not fit, is not remembered. */
#define RA_SITE_LINE_BITS 19

static int site_of(const char *file, int line, uint64_t *site) {
  uintptr_t address = (uintptr_t)file;
  if (line < 0 || line >= (1 << RA_SITE_LINE_BITS) || (uint64_t)address >> 48) return 0;
  *site = ((uint64_t)address >> 3 << RA_SITE_LINE_BITS) | (uint64_t)line;
  return 1;
}

static size_t fast_home(const sink *s, uint64_t path_hash, uint64_t site) {
  uint64_t mixed = (path_hash ^ (site * 0x9E3779B97F4A7C15ULL)) * 0xC2B2AE3D27D4EB4FULL;
  return (size_t)(mixed >> 32) & (s->fast_cap - 1);
}

/* An entry sits in its own slot or the next free one after it. The table is never more than three
 * quarters full and entries are only ever cleared all together, so a search ends at the first
 * empty slot. */
static struct fast_entry *fast_find(sink *s, uint64_t path_hash, uint64_t site) {
  size_t at = fast_home(s, path_hash, site);
  for (;; at = (at + 1) & (s->fast_cap - 1)) {
    struct fast_entry *e = &s->fast[at];
    if (e->path_id == 0) return NULL;
    if (e->path_hash == path_hash && e->site == site) return e;
  }
}

static int fast_full(const sink *s) {
  return s->fast_count * 4 >= s->fast_cap * 3;
}

/* Remembers a call: over its own entry if it has one, else in the first empty slot from its own.
 * A table that is full and cannot grow takes no more: the call goes over whatever is in its own
 * slot, and that one is forgotten. */
static void fast_store(sink *s, const struct fast_entry *call) {
  size_t home = fast_home(s, call->path_hash, call->site), at = home;
  while (s->fast[at].path_id != 0 && !(s->fast[at].path_hash == call->path_hash && s->fast[at].site == call->site)) {
    at = (at + 1) & (s->fast_cap - 1);
  }
  if (s->fast[at].path_id == 0) {
    if (!fast_full(s)) s->fast_count++;
    else if (s->fast[home].path_id != 0) at = home;
    else return;
  }
  s->fast[at] = *call;
}

/* Twice the room, with every call remembered again. Without the memory for it the table stays as
 * it is, and the calls it has no room for go through Ruby. */
static void fast_grow(sink *s) {
  size_t cap = s->fast_cap ? s->fast_cap * 2 : RA_FAST_START;
  struct fast_entry *grown = ra_calloc(cap, sizeof(struct fast_entry));
  if (!grown) return;

  struct fast_entry *was = s->fast;
  size_t was_cap = s->fast_cap;
  s->fast = grown;
  s->fast_cap = cap;
  s->fast_count = 0;
  for (size_t i = 0; i < was_cap; i++) {
    if (was[i].path_id) fast_store(s, &was[i]);
  }
  free(was);
}

/* The table is kept under three quarters full, so that a search is short and always meets an empty
 * slot. */
static int fast_room(sink *s) {
  if (!s->fast || (fast_full(s) && s->fast_cap < g_fast_most)) fast_grow(s);
  return s->fast != NULL;
}

/* A call the wrapper may handle by itself is inside a tree and outside the recorder's own capture. */
static int in_tree(const ra_state *st) {
  return !st->capturing && st->depth > 0 && st->uuid != 0;
}

/* The sink a fiber writes to, when the fiber has been told of one that is still there. */
static sink *fast_sink(const ra_state *st) {
  if (st->epoch != ra_epoch) return NULL;
  if (st->handle < 0 || (size_t)st->handle >= ra_sinks_cap) return NULL;
  sink *s = ra_sinks[st->handle];
  return (s && s->fast && !s->disabled && s->fast_since_slow < RA_FAST_BURST) ? s : NULL;
}

/* After Ruby has recorded a call: if it handed a row to a sink for this very call, remember the row
 * under the route and the call site, and that this fiber writes to that sink. */
void ra_fast_remember(ra_state *st, const char *file, int line) {
  if (st->last_path_id == 0 || st->last_step != st->step) return;
  if (st->last_handle < 0 || (size_t)st->last_handle >= ra_sinks_cap) return;
  sink *s = ra_sinks[st->last_handle];
  if (!s || !fast_room(s)) return;

  struct fast_entry call = { st->path_hash, 0, (uint32_t)st->last_path_id, (int32_t)st->last_file_id };
  int fits = st->last_path_id <= UINT32_MAX && st->last_file_id <= INT32_MAX;
  if (fits && site_of(file, line, &call.site)) fast_store(s, &call);
  s->fast_since_slow = 0;
  st->handle = st->last_handle;
  st->epoch = ra_epoch;
}

/* What gathers a call's values into rows: the stream, the fiber, and whether object ids are wanted. */
struct capture { sink *s; ra_state *st; int oids; };

/* The id a name has in the segment the stream is writing. The first time an object's name is wanted
 * there Ruby is asked, which defines it, and from then on it is read from the stream's table. -1 when
 * it cannot be had here, and the call then goes through Ruby.
 *
 * Asking Ruby lets other threads run, and one of them may end the recording and free the stream. A
 * stream that is closed moves the epoch on, so the stream is not touched again unless the epoch held. */
static int64_t name_id(struct capture *c, VALUE key, VALUE subject, VALUE kept, ID ask) {
  sink *s = c->s;
  if (!s->names && !(s->names = ra_calloc(RA_NAME_SLOTS, sizeof(ra_name)))) return -1;

  int64_t id = ra_names_find(s->names, key);
  if (id >= 0) return id;

  VALUE answer = rb_funcall(ra_trace, ask, 2, LONG2NUM(c->st->handle), subject);
  if (!FIXNUM_P(answer) || c->st->epoch != ra_epoch) return -1;
  if (kept != Qundef && ra_keep(kept)) ra_names_store(s->names, key, FIX2LONG(answer));
  return FIX2LONG(answer);
}

/* A value is recorded under its class's name. A class or module passed as a value is recorded under
 * the name Ruby gives its singleton class, and is keyed apart from its instances by the low bit, which
 * an object's address never has. A class with no name of its own is named after an ancestor, and
 * there may be any number of those, so its name is asked for each time. */
static int64_t value_class_id(struct capture *c, VALUE value) {
  int module = RB_TYPE_P(value, T_CLASS) || RB_TYPE_P(value, T_MODULE);
  VALUE klass = module ? value : rb_obj_class(value);
  VALUE kept = NIL_P(rb_mod_name(klass)) ? Qundef : klass;
  return name_id(c, module ? (klass | 1) : klass, value, kept, id_class_id);
}

/* Ruby makes the id of a number or a Symbol from its value, so 2500's is 5001, and a recording
 * holds no values. Those are written as 0, the id a value has when none was kept. */
static int64_t oid_of(VALUE value) {
  if (RB_INTEGER_TYPE_P(value) || RB_FLOAT_TYPE_P(value) || RB_SYMBOL_P(value)) return 0;
  return NUM2LL(rb_obj_id(value));
}

/* Adds a value to a row: its class and, when ids are wanted, its object id. A row stores MAX_ARGS
 * values, and the caller's count says how many there were. */
static int put_value(struct capture *c, slot *sl, VALUE value) {
  if (sl->argn >= MAX_ARGS) return 1;

  int64_t klass = value_class_id(c, value);
  if (klass < 0) return 0;
  if (c->oids) sl->arg_oids[sl->argn] = oid_of(value);
  sl->args[sl->argn++] = klass;
  return 1;
}

static void begin_slot(slot *sl, uint8_t kind, long uuid, long step) {
  memset(sl, 0, offsetof(slot, args));
  sl->recv_oid = 0;
  sl->kind = kind;
  sl->rec[0] = uuid;
  sl->rec[1] = step;
}

/* The tail of a call row. Tier 2 has one only when there are arguments. From tier 3 there is always
 * one, since the receiver's id is in it. `as_arg` is the keywords of a call to a method that takes
 * them as one more argument, or Qundef. */
static int call_tail(struct capture *c, slot *sl, int posc, const VALUE *argv, VALUE as_arg, VALUE self) {
  int count = posc + (as_arg != Qundef);
  if (!c->oids && count == 0) return 1;

  sl->tier = c->oids ? 3 : 2;
  sl->argc = count;
  if (c->oids) sl->recv_oid = oid_of(self);
  for (int i = 0; i < posc; i++) {
    if (!put_value(c, sl, argv[i])) return 0;
  }
  return as_arg == Qundef || put_value(c, sl, as_arg);
}

struct keyword_ctx { struct capture *c; slot *sl; int ok; };

static int put_keyword(VALUE key, VALUE value, VALUE p) {
  struct keyword_ctx *k = (struct keyword_ctx *)p;
  slot *sl = k->sl;
  if (sl->argn >= MAX_ARGS) return ST_STOP;

  int64_t name = SYMBOL_P(key) ? name_id(k->c, key, key, key, id_keyword_id) : -1;
  if (name < 0 || !put_value(k->c, sl, value)) {
    k->ok = 0;
    return ST_STOP;
  }
  sl->kw_names[sl->argn - 1] = name;
  return ST_CONTINUE;
}

/* The keywords row: each keyword's name, its value's class and, from tier 3, the value's id. A
 * keyword that is not a Symbol is left to Ruby. */
static int keywords_row(struct capture *c, slot *sl, VALUE kwargs) {
  struct keyword_ctx k = { c, sl, 1 };
  sl->tier = c->oids ? 3 : 2;
  sl->argc = (int64_t)RHASH_SIZE(kwargs);
  rb_hash_foreach(kwargs, put_keyword, (VALUE)&k);
  return k.ok;
}

/* The return row: the result's class and id, and for an Array the same of its first elements. */
static int return_row(struct capture *c, slot *sl, VALUE result) {
  int64_t klass = value_class_id(c, result);
  if (klass < 0) return 0;
  sl->rec[2] = klass;
  sl->rec[3] = oid_of(result);
  if (!RB_TYPE_P(result, T_ARRAY)) return 1;

  sl->tier = 1;
  sl->argc = RARRAY_LEN(result);
  for (long i = 0; i < RARRAY_LEN(result) && i < MAX_ARGS; i++) {
    if (!put_value(c, sl, RARRAY_AREF(result, i))) return 0;
  }
  return 1;
}

struct fast_ctx { int argc; VALUE *argv; ra_state *st; long uuid, step; int done; long id; VALUE self; };

static VALUE fast_super(VALUE p) {
  struct fast_ctx *c = (struct fast_ctx *)p;
  return rb_call_super_kw(c->argc, c->argv, RB_PASS_CALLED_KEYWORDS);
}

/* Runs however the call ends: a return, a raise, a block's return or a throw. */
static VALUE fast_leave(VALUE p) {
  struct fast_ctx *c = (struct fast_ctx *)p;
  if (!c->done) ra_state_pop(c->st);
  return Qnil;
}

/* The stream a fiber writes to, if it is still the one the fiber was told of. */
static sink *sink_now(const ra_state *st) {
  if (st->epoch != ra_epoch || st->handle < 0 || (size_t)st->handle >= ra_sinks_cap) return NULL;
  sink *s = ra_sinks[st->handle];
  return (s && !s->disabled) ? s : NULL;
}

/* What Ruby is handed when it writes the row that closes a call: the tree and the step. */
static VALUE outcome_key(const struct fast_ctx *c) {
  return rb_assoc_new(LONG2NUM(c->uuid), LONG2NUM(c->step));
}

/* The ivars the method writes, as they are now the call has returned: each one's name, class and
 * object id, laid out as a keywords row is. An ivar the call did not set reads as nil. The call is
 * recorded whether or not this row can be, so a name only Ruby could give drops the row alone. */
static void ivars_row(struct capture *cap, const struct fast_ctx *c) {
  const ra_ivars *watched = &ra_ivar_names[c->id];
  int count = ra_methods[c->id].ivarc;
  slot sl;
  begin_slot(&sl, SLOT_IVARS, c->uuid, c->step);
  sl.tier = 3;
  sl.argc = count;
  for (int i = 0; i < count; i++) {
    VALUE name = ID2SYM(watched->names[i]);
    int64_t named = name_id(cap, name, name, name, id_keyword_id);
    if (named < 0 || !put_value(cap, &sl, rb_ivar_get(c->self, watched->names[i]))) return;
    sl.kw_names[sl.argn - 1] = named;
  }
  if (cap->st->epoch == ra_epoch) ra_push_slot(cap->s, &sl);
}

/* The call has returned. It leaves the tree, and its return row is written here when the stream is
 * still there to write to, and by Ruby when it is not: after a fork, say, or the end of a recording. */
static VALUE fast_super_returning(VALUE p) {
  struct fast_ctx *c = (struct fast_ctx *)p;
  VALUE result = rb_call_super_kw(c->argc, c->argv, RB_PASS_CALLED_KEYWORDS);
  c->done = 1;
  ra_state_pop(c->st);

  slot sl;
  struct capture cap = { sink_now(c->st), c->st, 1 };
  begin_slot(&sl, SLOT_RETURN, c->uuid, c->step);
  if (cap.s && return_row(&cap, &sl, result)) {
    ra_push_slot(cap.s, &sl);
    if (ra_methods[c->id].ivarc) ivars_row(&cap, c);
  } else {
    rb_funcall(ra_trace, id_outcome, 3, outcome_key(c), Qnil, result);
  }
  return result;
}

/* A raise is rare, and its row names where it was raised, which Ruby works out. */
static void fast_raised(void *p, VALUE err) {
  struct fast_ctx *c = (struct fast_ctx *)p;
  if (c->done) return;
  c->done = 1;
  ra_state_pop(c->st);
  rb_funcall(ra_trace, id_outcome, 3, outcome_key(c), err, Qnil);
}

static VALUE fast_super_guarded(VALUE p) {
  int state = 0;
  VALUE result = rb_protect(fast_super_returning, p, &state);
  if (state) ra_carry_on(state, fast_raised, (void *)p);
  return result;
}

/* Tier 3 writes a row when the call returns, and tier 4 one when it raises as well. */
static VALUE fast_run(struct fast_ctx *c) {
  if (ra_tier >= 4) return rb_ensure(fast_super_guarded, (VALUE)c, fast_leave, (VALUE)c);
  if (ra_tier == 3) return rb_ensure(fast_super_returning, (VALUE)c, fast_leave, (VALUE)c);
  return rb_ensure(fast_super, (VALUE)c, fast_leave, (VALUE)c);
}

/* Gathers what a call carried into its call row and, when it has keywords of its own, a keywords
 * row. `given` is the call's keywords as a Hash, or Qundef when none were passed. Returns 0 for a
 * call that has to go through Ruby, with nothing written and the tree as it was. */
static int carried(struct capture *c, long id, int posc, const VALUE *argv, VALUE given, VALUE self,
                   slot *call, slot *keywords) {
  VALUE kwargs = Qundef, as_arg = Qundef;
  if (given != Qundef && RB_TYPE_P(given, T_HASH) && RHASH_SIZE(given) > 0) {
    if (ra_methods[id].hash_kw) as_arg = given; else kwargs = given;
  }
  if (!call_tail(c, call, posc, argv, as_arg, self)) return 0;
  if (kwargs != Qundef && !keywords_row(c, keywords, kwargs)) return 0;
  return kwargs == Qundef ? 1 : 2;
}

/* Whether the gate keeps the call on this route. A kept call may still have to go through Ruby,
 * which asks the gate too, so the answer is left on the fiber for it. */
static int gate_keeps(ra_state *st, uint64_t path_hash) {
  if (!ra_novelty_keep(g_novelty, path_hash)) return 0;
  st->kept = 1;
  st->kept_hash = path_hash;
  return 1;
}

/* What becomes of a call on this fiber before anything is written: it is outside a tree and Ruby's
 * to record, adaptive mode skips it, or it is kept. `key` and `path_hash` are the call's frame key
 * and the route it would take, filled in whenever the call is in a tree. */
enum verdict { OUTSIDE_TREE, SKIPPED, KEPT };

static enum verdict verdict_on(ra_state *st, long id, VALUE self, uint64_t *key, uint64_t *path_hash) {
  if (!in_tree(st)) return OUTSIDE_TREE;
  *key = ra_frame_key(id, self);
  *path_hash = ra_state_fold(st->path_hash, *key);
  return (g_novelty && !gate_keeps(st, *path_hash)) ? SKIPPED : KEPT;
}

/* What the fast path made of a call before it is made: Ruby's to record, with nothing written and
 * the tree as it was; skipped by adaptive mode, in its place in the tree; or kept, with its rows
 * written and its step now the state's. */
enum fast_outcome { FAST_RUBY, FAST_SKIPPED, FAST_KEPT };

/* `posc` and `argv` are the call's positional arguments and `given` its keywords as a Hash, or
 * Qundef when none were passed. */
static enum fast_outcome fast_enter(ra_state *st, long id, ra_site *from, int posc, const VALUE *argv, VALUE given,
                                    VALUE self) {
  uint64_t key, path_hash;
  if (!ra_state_room(st)) return FAST_RUBY;   /* Ruby is refused the same, and counts it */
  switch (verdict_on(st, id, self, &key, &path_hash)) {
    case OUTSIDE_TREE: return FAST_RUBY;
    case SKIPPED:
      st->step++;
      ra_state_push(st, key, 0);
      return FAST_SKIPPED;
    case KEPT: break;
  }

  uint64_t site;
  sink *s = fast_sink(st);
  int placed = s && ra_site_known(from) && site_of(from->file, from->line, &site);
  struct fast_entry *e = placed ? fast_find(s, path_hash, site) : NULL;
  if (!e) return FAST_RUBY;

  slot call, keywords;
  int rows = 1;
  begin_slot(&call, SLOT_CALL, st->uuid, st->step + 1);
  call.rec[2] = e->path_id;
  call.rec[3] = e->file_id;
  call.rec[4] = from->line;
  if (ra_tier >= 2) {
    struct capture cap = { s, st, ra_tier >= 3 };
    begin_slot(&keywords, SLOT_KWARGS, st->uuid, st->step + 1);
    if (!(rows = carried(&cap, id, posc, argv, given, self, &call, &keywords))) return FAST_RUBY;
  }

  st->step++;
  st->kept = 0;
  ra_state_push(st, key, 0);
  ra_push_slot(s, &call);
  if (rows == 2) ra_push_slot(s, &keywords);
  s->fast_since_slow++;
  ra_fast_rows++;
  return FAST_KEPT;
}

/* Writes the rows for a call seen before and makes the call, or returns Qundef for Ruby to record it. */
VALUE ra_fast_call(ra_state *st, long id, ra_site *from, int argc, VALUE *argv, VALUE self) {
  int posc = argc;
  VALUE given = Qundef;
  if (argc > 0 && rb_keyword_given_p()) given = argv[--posc];

  struct fast_ctx c = { argc, argv, st, 0, 0, 0, id, self };
  switch (fast_enter(st, id, from, posc, argv, given, self)) {
    case FAST_RUBY: break;
    case FAST_SKIPPED: return rb_ensure(fast_super, (VALUE)&c, fast_leave, (VALUE)&c);
    case FAST_KEPT:
      c.uuid = st->uuid;
      c.step = st->step;
      return fast_run(&c);
  }
  return Qundef;
}

/* Where a wrapper written in Ruby was called from: the nearest Ruby frame above the wrapper's own,
 * which is two frames above the C function the wrapper asks from. A C method between them, `send`
 * or `Array#map`, has no file and is passed over, as rb_sourcefile passes over it for the C wrapper. */
#define RA_SITE_FRAMES 8

int ra_site_above(ra_site *site) {
  VALUE frames[RA_SITE_FRAMES];
  int lines[RA_SITE_FRAMES];
  int count = rb_profile_frames(0, RA_SITE_FRAMES, frames, lines);
  for (int i = 2; i < count; i++) {
    VALUE path = rb_profile_frame_path(frames[i]);
    if (NIL_P(path)) continue;
    site->file = RSTRING_PTR(path);
    site->line = lines[i];
    return 1;
  }
  return 0;
}

/* The frames between the Ruby recorder and the call site when a Ruby wrapper asks it to record a
 * call: this function's and the wrapper's own, one more than the C wrapper puts there. */
#define RA_RUBY_WRAPPER_DEPTH 3

/* The tree and the step of a kept call that has a row to write when it ends, as one Integer while
 * both fit, so that a recorded call allocates nothing on its way in. Ruby's own token for such a
 * call is the pair [uuid, step], and leave takes either. */
#define RA_TOKEN_BITS 30

static VALUE outcome_token(long uuid, long step) {
  if (uuid < 0 || uuid >> RA_TOKEN_BITS || step < 0 || step >> RA_TOKEN_BITS) {
    return rb_assoc_new(LONG2NUM(uuid), LONG2NUM(step));
  }
  return LONG2FIX((uuid << RA_TOKEN_BITS) | step);
}

static int token_parts(VALUE token, long *uuid, long *step) {
  if (FIXNUM_P(token)) {
    long packed = FIX2LONG(token);
    *uuid = packed >> RA_TOKEN_BITS;
    *step = packed & ((1L << RA_TOKEN_BITS) - 1);
    return 1;
  }
  if (RB_TYPE_P(token, T_ARRAY) && RARRAY_LEN(token) == 2) {
    *uuid = NUM2LONG(rb_ary_entry(token, 0));
    *step = NUM2LONG(rb_ary_entry(token, 1));
    return 1;
  }
  return 0;
}

/* The token as Ruby's recorder knows it, for the rows it writes. */
static VALUE token_pair(VALUE token, long uuid, long step) {
  return FIXNUM_P(token) ? rb_assoc_new(LONG2NUM(uuid), LONG2NUM(step)) : token;
}

/* enter(id, receiver, *args, **kwargs): a wrapper written in Ruby stands in front of the method
 * with this registry id and has been called. Everything the C wrapper does before it calls super
 * happens here, and the wrapper is handed what to give leave once the call is done: nil when there
 * is nothing to close, the fiber's State for a call that only took its place in the tree, or the
 * recorder's token for a call with a row to write when it ends. The arguments are the method's own,
 * passed on as they are from tier 2 up and for a method_missing, and gathered into an Array only
 * for a call Ruby records. */
static VALUE wrapper_enter(int argc, VALUE *argv, VALUE self) {
  rb_check_arity(argc, 2, UNLIMITED_ARGUMENTS);
  VALUE id = argv[0], receiver = argv[1];
  if (!ra_enabled || !FIXNUM_P(id)) return Qnil;

  int posc = argc - 2;
  const VALUE *values = argv + 2;
  VALUE given = Qundef;
  if (posc > 0 && rb_keyword_given_p()) given = values[--posc];

  long method = FIX2LONG(id);
  VALUE state = ra_state_current_object();
  ra_state *st = NIL_P(state) ? NULL : ra_state_of(state);
  ra_site from = { NULL, 0, 0, 1 };

  if (st && ra_fast_method(method)) {
    switch (fast_enter(st, method, &from, posc, values, given, receiver)) {
      case FAST_SKIPPED: return state;
      case FAST_KEPT: return ra_tier >= 3 ? outcome_token(st->uuid, st->step) : state;
      case FAST_RUBY: st->last_path_id = 0; break;
    }
  }

  ra_slow_calls++;
  VALUE args = (ra_tier >= 2 || posc > 0 || given != Qundef) ? rb_ary_new_from_values(posc, values) : Qnil;
  VALUE kwargs = given == Qundef ? Qnil : given;
  VALUE token = rb_funcall(ra_trace, id_before, 5, id, receiver, args, kwargs, INT2FIX(RA_RUBY_WRAPPER_DEPTH));
  if (st) st->kept = 0;
  if (NIL_P(token)) return Qnil;
  if (st && ra_site_known(&from)) ra_fast_remember(st, from.file, from.line);
  RB_GC_GUARD(args);
  return token;
}

/* Ruby's token for a probed call: [uuid, step, true]. Its values are Ruby's to write, at any tier. */
static int probe_token(VALUE token) {
  return RB_TYPE_P(token, T_ARRAY) && RARRAY_LEN(token) == 3;
}

/* The row that closes a call recorded with one to write when it ends: its return at tier 3, or at
 * tier 4 the raise that ended it. */
static void close_row(ra_state *st, VALUE token, VALUE result, VALUE error) {
  long uuid, step;
  if (probe_token(token)) {
    rb_funcall(ra_trace, id_outcome, 3, token, error, result);
    return;
  }
  if (!token_parts(token, &uuid, &step)) return;
  if (!NIL_P(error)) {
    if (ra_tier >= 4) rb_funcall(ra_trace, id_outcome, 3, token_pair(token, uuid, step), error, Qnil);
    return;
  }

  slot sl;
  struct capture cap = { st ? sink_now(st) : NULL, st, 1 };
  begin_slot(&sl, SLOT_RETURN, uuid, step);
  if (cap.s && return_row(&cap, &sl, result)) {
    ra_push_slot(cap.s, &sl);
  } else {
    rb_funcall(ra_trace, id_outcome, 3, token_pair(token, uuid, step), Qnil, result);
  }
}

/* leave(token, result = nil, error = nil, finished = false): the call a Ruby wrapper entered has
 * ended. It leaves the tree, and a call that was recorded with a row to write when it ends gets it.
 * `finished` is false for a call that ended without returning or raising, a block's return or a
 * throw through it, which has no row. In errors-only recording Ruby is told when the call was its
 * tree's root, after the row that closes it is written. */
static VALUE wrapper_leave(int argc, VALUE *argv, VALUE self) {
  VALUE token, result, error, finished;
  rb_scan_args(argc, argv, "13", &token, &result, &error, &finished);
  if (ra_state_p(token)) {
    ra_state_pop(ra_state_of(token));
    return Qnil;
  }

  ra_state *st = ra_state_current();
  if (st) ra_state_pop(st);
  if (RTEST(finished)) close_row(st, token, result, error);
  if (ra_hold && st && st->depth == 0) rb_funcall(ra_trace, id_tree_ended, 1, error);
  return Qnil;
}

/* pass_on(error): a wrapper written in Ruby has rescued the exception its call raised, to hand it
 * to leave, and sends it on its way here. A `raise` there would send the exception `exception` and
 * `backtrace` again, see RA_TAG_RAISE. Anything but an exception is refused, as `raise` refuses
 * it: the jump would take the VM down with nothing to raise. */
static VALUE wrapper_pass_on(VALUE self, VALUE error) {
  if (!rb_obj_is_kind_of(error, rb_eException)) rb_raise(rb_eTypeError, "exception object expected");
  rb_set_errinfo(error);
  rb_jump_tag(RA_TAG_RAISE);
  /* coverage:off -- return after a call that does not return */
  return Qnil;
  /* coverage:on */
}

/* The same pair for a hook written into the method's own body, which keeps no local between the two
 * calls: a call inside a tree is pushed whether the gate keeps or skips it, and the leave finds the
 * fiber's state again and pops. The kept call is still not recorded. */
static VALUE wrapper_skip_enter_current(VALUE self, VALUE id, VALUE receiver) {
  ra_state *st = ra_state_current();
  if (!st) return Qnil;

  uint64_t key, path_hash;
  if (!ra_state_room(st)) rb_syserr_fail(ENOMEM, "runtime_analysis native: no memory for a deeper tree");
  if (verdict_on(st, NUM2LONG(id), receiver, &key, &path_hash) == OUTSIDE_TREE) return Qnil;
  st->kept = 0;
  st->step++;
  ra_state_push(st, key, 0);
  return Qnil;
}

static VALUE wrapper_skip_leave_current(VALUE self) {
  ra_state *st = ra_state_current();
  if (st && st->depth > 0) ra_state_pop(st);
  return Qnil;
}

#ifdef RA_TESTING
/* The line the running method was called from, found the way a profiler finds it: by walking the
 * frames above the method's own. A hook inside a method's body has to look two frames up for its
 * call site, where a wrapper reads the frame it runs in. For the benchmark and its spec. */
static VALUE testing_caller_line(VALUE self) {
  VALUE frames[3];
  int lines[3];
  if (rb_profile_frames(0, 3, frames, lines) < 3) return Qnil;
  rb_profile_frame_path(frames[2]);
  return INT2FIX(lines[2]);
}

/* For specs: the most entries a stream's table may grow to, or nil for the usual limit. */
static VALUE testing_set_fast_most(VALUE self, VALUE entries) {
  g_fast_most = NIL_P(entries) ? RA_FAST_MOST : NUM2SIZET(entries);
  return entries;
}

/* For specs: sends every call through Ruby, to compare what the two paths write. */
static VALUE testing_set_fast_path(VALUE self, VALUE on) {
  ra_fast = RTEST(on) ? 1 : 0;
  return on;
}

void Init_ra_fast_testing(VALUE mTesting) {
  rb_define_singleton_method(mTesting, "caller_line", testing_caller_line, 0);
  rb_define_singleton_method(mTesting, "fast_most=", testing_set_fast_most, 1);
  rb_define_singleton_method(mTesting, "fast_path=", testing_set_fast_path, 1);
}
#endif

void Init_ra_fast(VALUE mWrapper) {
  id_class_id = rb_intern("class_id");
  id_keyword_id = rb_intern("keyword_id");
  id_outcome = rb_intern("record_outcome");
  id_before = rb_intern("record_before_native");
  id_tree_ended = rb_intern("tree_ended");
  rb_gc_register_address(&g_novelty_object);

  rb_define_singleton_method(mWrapper, "frame_key", wrapper_frame_key, 2);
  rb_define_singleton_method(mWrapper, "register", wrapper_register, 5);
  rb_define_singleton_method(mWrapper, "watch_ivars", wrapper_watch_ivars, 2);
  rb_define_singleton_method(mWrapper, "enter", wrapper_enter, -1);
  rb_define_singleton_method(mWrapper, "leave", wrapper_leave, -1);
  rb_define_singleton_method(mWrapper, "pass_on", wrapper_pass_on, 1);
  rb_define_singleton_method(mWrapper, "skip_enter_current", wrapper_skip_enter_current, 2);
  rb_define_singleton_method(mWrapper, "skip_leave_current", wrapper_skip_leave_current, 0);
}
