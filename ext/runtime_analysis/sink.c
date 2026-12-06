#include "sink.h"
#include "state.h"
#include "fast.h"
#include <errno.h>
#include <poll.h>
#include <sched.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* The streams, and what Ruby calls on one: open it, hand it rows, roll it to a new file, close it.
 * Each row Ruby hands over is copied into a slot on the stack and pushed onto the stream's ring. */

sink        **ra_sinks = NULL;
size_t        ra_sinks_cap = 0;
unsigned long ra_epoch = 1;
int64_t       ra_write_errors = 0;

/* Process-wide drop total from sinks that have already been closed, so a short-lived thread's drops are
 * not lost when its sink is torn down. Touched only under the GVL (teardown and stats both hold it), so
 * it needs no atomic of its own; live sinks' drops are summed lock-free from their per-sink counters. */
static int64_t g_closed_dropped = 0;

/* Reports the first fault on a sink to stderr, once, without ever waiting. If stderr cannot take the
 * line this instant, as when a terminal or a process manager has stalled the pipe, the line is
 * dropped, and Ruby can still see the fault through #dropped and #disabled?. Called only on the
 * writer thread and never with the sink's lock held, so the producer cannot be held up behind it. */
void ra_report_once(sink *s, const char *msg) {
  if (s->diag_reported) return;
  s->diag_reported = 1;

  struct pollfd pfd = { .fd = STDERR_FILENO, .events = POLLOUT, .revents = 0 };
  if (poll(&pfd, 1, 0) == 1 && (pfd.revents & POLLOUT)) {
    ssize_t written = write(STDERR_FILENO, msg, strlen(msg));
    (void)written;   /* best-effort: a short or failed write must still not disturb the host */
  }
}

static long registry_insert(sink *s) {
  for (size_t i = 0; i < ra_sinks_cap; i++) {
    if (!ra_sinks[i]) { ra_sinks[i] = s; return (long)i; }
  }
  size_t old = ra_sinks_cap;
  size_t want = old ? old * 2 : 8;
  sink **grown = ra_realloc(ra_sinks, want * sizeof(sink *));
  if (!grown) return -1;   /* keep the existing table intact; caller raises */
  ra_sinks = grown;
  for (size_t i = old; i < want; i++) ra_sinks[i] = NULL;
  ra_sinks_cap = want;
  ra_sinks[old] = s;
  return (long)old;
}

/* Native::Sink, which is what Ruby holds of a stream: its place in the table, and the stream that
 * was there when it was opened. A close, or a fork, leaves the place empty or holding another
 * stream, and the object then names nothing. */
typedef struct { long handle; sink *opened; } sink_ref;

static const rb_data_type_t sink_type = {
  "RuntimeAnalysis::Native::Sink",
  { NULL, RUBY_DEFAULT_FREE, NULL, },
  0, 0, RUBY_TYPED_FREE_IMMEDIATELY
};

static sink_ref *ref_of(VALUE self) {
  sink_ref *ref;
  TypedData_Get_Struct(self, sink_ref, &sink_type, ref);
  return ref;
}

static sink *open_sink(const sink_ref *ref) {
  long h = ref->handle;
  return (h >= 0 && (size_t)h < ra_sinks_cap && ra_sinks[h] == ref->opened) ? ref->opened : NULL;
}

sink *ra_sink_of(VALUE self) {
  sink *s = open_sink(ref_of(self));
  if (!s) rb_raise(rb_eRuntimeError, "runtime_analysis native: this sink is closed");
  return s;
}

static void teardown(sink *s);

/* The system had no memory for a stream. The error is one the recorder catches and counts, so the
 * program that was being recorded carries on. NoMemoryError would have passed through it. */
NORETURN(static void no_memory(void));
static void no_memory(void) {
  rb_syserr_fail(ENOMEM, "runtime_analysis native: no memory for a stream");
}

/* A stream that could not be opened leaves no segment behind: an empty one would read as a
 * thread that recorded nothing. `fresh` says the file was not there before this stream, and one
 * an earlier recording wrote is left as it was. */
static void give_up_file(FILE *f, const char *path, int fresh) {
  if (f) fclose(f);
  if (fresh) unlink(path);
}

/* A stream with no path holds: it has no file until it is told to keep a request, see hold.c.
 * The memory is asked for before the file is opened, so that a stream there is no memory for
 * creates nothing. */
static sink *new_sink(const char *path, size_t cap, int fresh) {
  sink *s = ra_calloc(1, sizeof(sink));
  uint64_t *words = s ? ra_calloc(cap, sizeof(uint64_t)) : NULL;
  if (!s || !words) { free(s); free(words); no_memory(); }

  FILE *f = path ? fopen(path, "a") : NULL;
  if (path && !f) {
    int failed = errno;
    free(s);
    free(words);
    rb_syserr_fail(failed, "could not open runtime_analysis native output file");
  }
  s->words = words;
  s->cap = cap;
  s->file = f;
  s->hold = !path;
  s->strings.width = 3;
  s->paths.width = PATH_FIELDS;
  s->strings.top = s->paths.top = -1;
  if (f) s->bytes_written = ra_mark_format(f);
  s->running = 1;
  pthread_mutex_init(&s->mu, NULL);
  pthread_cond_init(&s->not_empty, NULL);
  ra_gather_init(&s->gather);

  if (ra_thread_create(&s->consumer, NULL, ra_consumer_main, s) != 0) {
    pthread_mutex_destroy(&s->mu);
    pthread_cond_destroy(&s->not_empty);
    pthread_cond_destroy(&s->gather);
    give_up_file(f, path, fresh);
    free(s->words);
    free(s);
    rb_raise(rb_eRuntimeError, "could not start runtime_analysis native consumer thread");
  }
  s->consumer_started = 1;
  return s;
}

static VALUE open_stream(VALUE klass, const char *path, VALUE capacity) {
  long requested = NIL_P(capacity) ? (1 << 16) : NUM2LONG(capacity);
  if (requested < 0) rb_raise(rb_eArgError, "runtime_analysis native capacity must be non-negative");
  size_t cap = (size_t)(requested < 2 ? 2 : requested) * RA_WORDS_PER_UNIT;

  sink_ref *ref;
  VALUE self = TypedData_Make_Struct(klass, sink_ref, &sink_type, ref);
  ref->handle = -1;
  int fresh = path && access(path, F_OK) != 0;
  sink *s = new_sink(path, cap, fresh);
  ref->handle = registry_insert(s);
  if (ref->handle < 0) {   /* no room in the table: unwind the sink, then raise */
    teardown(s);
    give_up_file(NULL, path, fresh);
    no_memory();
  }
  ref->opened = s;
  return self;
}

/* Sink.open(path, capacity): a stream writing to `path`, with a ring of `capacity` units of 512
 * bytes. */
static VALUE sink_open(int argc, VALUE *argv, VALUE klass) {
  VALUE path, capacity;
  rb_scan_args(argc, argv, "11", &path, &capacity);
  return open_stream(klass, StringValueCStr(path), capacity);
}

/* Sink.hold(capacity): a stream that writes nothing until it is told to keep what it holds. */
static VALUE sink_hold(int argc, VALUE *argv, VALUE klass) {
  VALUE capacity;
  rb_scan_args(argc, argv, "01", &capacity);
  return open_stream(klass, NULL, capacity);
}

/* The stream's number, which the wrapper names when it asks Ruby for a class's id. */
static VALUE sink_handle(VALUE self) {
  return LONG2NUM(ref_of(self)->handle);
}

/* define(id, string): a dictionary entry. The bytes are copied, and the writer frees the copy. */
static VALUE sink_define(VALUE self, VALUE id, VALUE str) {
  sink *s = ra_sink_of(self);

  slot sl;
  memset(&sl, 0, sizeof(sl));
  sl.kind = SLOT_DICT;
  sl.dict_id = NUM2LL(id);

  if (NIL_P(str)) {
    sl.dict_str.ptr = NULL;
    sl.dict_str.len = -1;   /* interned nil -> JSON null on the way out */
  } else {
    StringValue(str);
    long len = RSTRING_LEN(str);
    char *copy = ra_malloc(len ? len : 1);
    if (!copy) {   /* OOM copying the string: drop it rather than raise into the traced program */
      pthread_mutex_lock(&s->mu);
      __atomic_fetch_add(&s->dropped, 1, __ATOMIC_RELAXED);
      pthread_mutex_unlock(&s->mu);
      return Qnil;
    }
    memcpy(copy, RSTRING_PTR(str), len);
    sl.dict_str.ptr = copy;
    sl.dict_str.len = len;
  }

  ra_push_slot(s, &sl);
  return Qnil;
}

/* Each kind of row arrives as the array of integers it is written as, strings already interned. */

static long at_least(VALUE fields, long count, const char *what) {
  long len = RARRAY_LEN(fields);
  if (len < count) rb_raise(rb_eArgError, "runtime_analysis native %s must have at least %ld fields", what, count);
  return len;
}

static int capped(long entries) {
  return entries > MAX_ARGS ? MAX_ARGS : (int)entries;
}

/* An unwind, an entry or an answered row: `count` integers and nothing after them. */
static void plain_row(slot *sl, VALUE fields, int count, const char *what) {
  at_least(fields, count, what);
  for (int i = 0; i < count; i++) sl->rec[i] = NUM2LL(RARRAY_AREF(fields, i));
}

/* A path: PATH_FIELDS integers, of which whether the callee is a class method may also be given as
 * Ruby's own true or false. */
static void path_row(slot *sl, VALUE fields) {
  at_least(fields, PATH_FIELDS, "path");
  for (int i = 0; i < PATH_FIELDS; i++) {
    VALUE field = RARRAY_AREF(fields, i);
    sl->rec[i] = (i == F_PATH_CLASS_METHOD && !FIXNUM_P(field)) ? RTEST(field) : NUM2LL(field);
  }
}

/* A call: the CALL_FIELDS integers, then nothing, or [2, argc, class...], or
 * [3, argc, receiver id, (class, object id)...]. Any other tier is caught by the writer's guard. */
static void call_row(slot *sl, VALUE fields) {
  long len = at_least(fields, CALL_FIELDS, "call");
  for (int i = 0; i < CALL_FIELDS; i++) sl->rec[i] = NUM2LL(RARRAY_AREF(fields, i));
  if (len == CALL_FIELDS) return;

  const long tail = CALL_FIELDS + 2;
  at_least(fields, tail, "call with arguments");
  sl->tier = NUM2LL(RARRAY_AREF(fields, CALL_FIELDS));
  sl->argc = NUM2LL(RARRAY_AREF(fields, CALL_FIELDS + 1));
  if (sl->tier == 2) {
    sl->argn = capped(len - tail);
    for (int j = 0; j < sl->argn; j++) sl->args[j] = NUM2LL(RARRAY_AREF(fields, tail + j));
  } else if (sl->tier == 3) {
    at_least(fields, tail + 1, "tier 3 call");
    sl->recv_oid = NUM2LL(RARRAY_AREF(fields, tail));
    sl->argn = capped((len - tail - 1) / 2);
    for (int j = 0; j < sl->argn; j++) {
      sl->args[j]     = NUM2LL(RARRAY_AREF(fields, tail + 1 + 2 * j));
      sl->arg_oids[j] = NUM2LL(RARRAY_AREF(fields, tail + 2 + 2 * j));
    }
  }
}

/* A return: [tree, step, class, object id], and for an Array its true size and the class and id of
 * each element stored. A tier of 1 tells the writer the elements are there. */
static void return_row(slot *sl, VALUE fields) {
  long len = at_least(fields, 4, "return");
  for (int i = 0; i < 4; i++) sl->rec[i] = NUM2LL(RARRAY_AREF(fields, i));
  if (len == 4) return;

  sl->tier = 1;
  sl->argc = NUM2LL(RARRAY_AREF(fields, 4));
  sl->argn = capped((len - 5) / 2);
  for (int j = 0; j < sl->argn; j++) {
    sl->args[j]     = NUM2LL(RARRAY_AREF(fields, 5 + 2 * j));
    sl->arg_oids[j] = NUM2LL(RARRAY_AREF(fields, 6 + 2 * j));
  }
}

/* Keywords: [tree, step, tier, count], then each keyword's name and class and, at tier 3, its
 * value's object id. */
#define KW_HEADER 4
static void keywords_row(slot *sl, VALUE fields) {
  long len = at_least(fields, KW_HEADER, "kwargs row");
  sl->rec[0] = NUM2LL(RARRAY_AREF(fields, 0));
  sl->rec[1] = NUM2LL(RARRAY_AREF(fields, 1));
  sl->tier   = NUM2LL(RARRAY_AREF(fields, 2));
  sl->argc   = NUM2LL(RARRAY_AREF(fields, 3));

  int width = sl->tier == 3 ? 3 : 2;
  sl->argn = capped((len - KW_HEADER) / width);
  for (int j = 0; j < sl->argn; j++) {
    long base = KW_HEADER + (long)j * width;
    sl->kw_names[j] = NUM2LL(RARRAY_AREF(fields, base));
    sl->args[j]     = NUM2LL(RARRAY_AREF(fields, base + 1));
    if (width == 3) sl->arg_oids[j] = NUM2LL(RARRAY_AREF(fields, base + 2));
  }
}

/* The fiber's state is told the call row Ruby has just handed over, so that the wrapper, when Ruby
 * returns to it, can remember the row for the next call like this one. */
static void note_call(VALUE self, const slot *sl) {
  ra_state *st = ra_state_current();
  if (!st) return;
  st->last_handle = ref_of(self)->handle;
  st->last_step = sl->rec[1];
  st->last_path_id = sl->rec[2];
  st->last_file_id = sl->rec[3];
}

static uint8_t fill_row(slot *sl, int op, VALUE fields) {
  switch (op) {
    case OP_CALL:     call_row(sl, fields); return SLOT_CALL;
    case OP_RETURN:   return_row(sl, fields); return SLOT_RETURN;
    case OP_KWARGS:   keywords_row(sl, fields); return SLOT_KWARGS;
    case OP_PATH:     path_row(sl, fields); return SLOT_PATH;
    case OP_UNWIND:   plain_row(sl, fields, 7, "unwind"); return SLOT_UNWIND;
    case OP_ENTRY:    plain_row(sl, fields, 2, "entry"); return SLOT_ENTRY;
    case OP_ANSWERED: plain_row(sl, fields, 3, "answered row"); return SLOT_ANSWERED;
    case OP_INNER_ENTRY: plain_row(sl, fields, 2, "inner entry"); return SLOT_INNER_ENTRY;
    case OP_VALUE:    plain_row(sl, fields, 6, "value row"); return SLOT_VALUE;
    default: rb_raise(rb_eArgError, "runtime_analysis native: no row of kind %d", op);
  }
}

/* write(kind, fields): one row, of the kind its opcode names. */
static VALUE sink_write(VALUE self, VALUE kind, VALUE fields) {
  sink *s = ra_sink_of(self);
  Check_Type(fields, T_ARRAY);

  slot sl;
  memset(&sl, 0, sizeof(sl));
  sl.kind = fill_row(&sl, NUM2INT(kind), fields);
  if (sl.kind == SLOT_CALL) note_call(self, &sl);
  ra_push_slot(s, &sl);
  return Qnil;
}

/* roll(path): the rows after this one go to a new file. */
static VALUE sink_roll(VALUE self, VALUE path) {
  sink *s = ra_sink_of(self);
  if (s->hold) return Qnil;   /* it has no file to roll from */

  StringValue(path);
  long len = RSTRING_LEN(path);
  char *copy = ra_malloc(len + 1);
  if (!copy) {   /* OOM copying the path: drop the roll rather than raise into the traced program */
    pthread_mutex_lock(&s->mu);
    __atomic_fetch_add(&s->dropped, 1, __ATOMIC_RELAXED);
    pthread_mutex_unlock(&s->mu);
    return Qnil;
  }
  memcpy(copy, RSTRING_PTR(path), len);
  copy[len] = '\0';

  slot sl;
  memset(&sl, 0, sizeof(sl));
  sl.kind = SLOT_ROLL;
  sl.dict_str.ptr = copy;
  sl.dict_str.len = len;

  ra_fast_forget(s);   /* the next segment spells its paths and strings out again */
  ra_push_slot(s, &sl);
  return Qnil;
}

/* Read without the ring's lock. Ruby compares it with the size to rotate at, and a value that is a
 * few rows old does that as well. */
static VALUE sink_bytes_written(VALUE self) {
  return LL2NUM(ra_sink_of(self)->bytes_written);
}

/* The rows this sink has dropped, for want of room or after it was disabled. */
static VALUE sink_dropped(VALUE self) {
  return LL2NUM(__atomic_load_n(&ra_sink_of(self)->dropped, __ATOMIC_RELAXED));
}

/* True once an invariant guard has disabled this sink. Ruby asks at the start of each call tree and
 * opens a fresh sink when it has. */
static VALUE sink_disabled_p(VALUE self) {
  return ra_sink_of(self)->disabled ? Qtrue : Qfalse;
}

static void teardown(sink *s) {
  pthread_mutex_lock(&s->mu);
  s->running = 0;
  pthread_cond_broadcast(&s->not_empty);
  pthread_cond_broadcast(&s->gather);
  pthread_mutex_unlock(&s->mu);

  pthread_join(s->consumer, NULL);

  /* The sink's drops go into the process total before it is freed. Ruby holds the GVL here, as it
   * does when it reads the total. */
  g_closed_dropped += __atomic_load_n(&s->dropped, __ATOMIC_RELAXED);

  if (s->file) {
    fflush(s->file);
    fclose(s->file);
  }
  ra_hold_free(s);
  free(s->words);
  free(s->fast);
  free(s->names);
  free(s);
  ra_epoch++;   /* a fiber may still hold this sink's handle */
}

/* close: the rows still on the ring are written and the file is closed. False for a sink that was
 * closed already. */
static VALUE sink_close(VALUE self) {
  sink_ref *ref = ref_of(self);
  sink *s = open_sink(ref);
  if (!s) return Qfalse;

  ra_sinks[ref->handle] = NULL;
  ref->opened = NULL;
  teardown(s);
  return Qtrue;
}

/* The counters for the whole process. Each sink counts its own drops, so a recording thread only
 * ever writes to its own counter, and the sum over the sinks is made here, when Ruby asks. Ruby
 * holds the GVL as it asks, which is what keeps the table of sinks still while it is read. Drops
 * from sinks already closed are in g_closed_dropped. */
static VALUE native_stats(VALUE self) {
  int64_t dropped = g_closed_dropped;
  long streams = 0, disabled = 0;
  for (size_t i = 0; i < ra_sinks_cap; i++) {
    sink *s = ra_sinks[i];
    if (!s) continue;
    streams++;
    dropped += __atomic_load_n(&s->dropped, __ATOMIC_RELAXED);
    if (s->disabled) disabled++;
  }

  VALUE h = rb_hash_new();
  rb_hash_aset(h, ID2SYM(rb_intern("dropped")), LL2NUM(dropped));
  rb_hash_aset(h, ID2SYM(rb_intern("streams")), LONG2NUM(streams));
  rb_hash_aset(h, ID2SYM(rb_intern("disabled")), LONG2NUM(disabled));
  rb_hash_aset(h, ID2SYM(rb_intern("write_errors")), LL2NUM(__atomic_load_n(&ra_write_errors, __ATOMIC_RELAXED)));
  rb_hash_aset(h, ID2SYM(rb_intern("fast")), LL2NUM(ra_fast_rows));
  rb_hash_aset(h, ID2SYM(rb_intern("slow")), LL2NUM(ra_slow_calls));
  return h;
}

/* Called in the child after a fork. No writer thread came across, and a ring's lock may have been
 * held when the fork happened, so the child leaves every sink it inherited alone and opens its own.
 * It does not flush or close an inherited FILE: the buffer holds bytes the parent has yet to write,
 * and flushing the child's copy would write them twice. The inherited sinks' memory is not freed
 * in the child. */
static VALUE native_reset_after_fork(VALUE self) {
  for (size_t i = 0; i < ra_sinks_cap; i++) ra_sinks[i] = NULL;
  ra_epoch++;
  return Qnil;
}

/* In a forked child the sinks are the parent's, with no thread draining them. The Ruby side opens
 * new ones on its next call, and until then no fiber may write to an old one the fast way. */
static void forked_child(void) {
  ra_epoch++;
}

void Init_ra_sink(VALUE mNative) {
  pthread_atfork(NULL, NULL, forked_child);
  rb_define_const(mNative, "FORMAT_VERSION", INT2FIX(RA_FORMAT_VERSION));
  rb_define_singleton_method(mNative, "stats", native_stats, 0);
  rb_define_singleton_method(mNative, "reset_after_fork", native_reset_after_fork, 0);

  VALUE cSink = rb_define_class_under(mNative, "Sink", rb_cObject);
  rb_undef_alloc_func(cSink);
  rb_define_singleton_method(cSink, "open", sink_open, -1);
  rb_define_singleton_method(cSink, "hold", sink_hold, -1);
  Init_ra_hold(cSink);
  rb_define_method(cSink, "handle", sink_handle, 0);
  rb_define_method(cSink, "define", sink_define, 2);
  rb_define_method(cSink, "write", sink_write, 2);
  rb_define_method(cSink, "roll", sink_roll, 1);
  rb_define_method(cSink, "bytes_written", sink_bytes_written, 0);
  rb_define_method(cSink, "dropped", sink_dropped, 0);
  rb_define_method(cSink, "disabled?", sink_disabled_p, 0);
  rb_define_method(cSink, "close", sink_close, 0);
}
