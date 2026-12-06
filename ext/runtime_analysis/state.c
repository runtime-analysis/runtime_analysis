#include "state.h"
#include "os.h"
#include <errno.h>

static long g_tree_sequence = 0;   /* the last tree number handed out in this process */
static ID   id_gem, id_state_key;

static void state_mark(void *ptr) {
  rb_gc_mark(((ra_state *)ptr)->entry_point);
  rb_gc_mark(((ra_state *)ptr)->inner_entry);
}

static void state_free(void *ptr) {
  ra_state *st = ptr;
  free(st->hashes);
  free(st->gem_runs);
  xfree(st);
}

static size_t state_memsize(const void *ptr) {
  const ra_state *st = ptr;
  return sizeof(ra_state) + st->cap * (sizeof(uint64_t) + sizeof(long));
}

static const rb_data_type_t state_type = {
  "RuntimeAnalysis::Trace::State",
  { state_mark, state_free, state_memsize, },
  0, 0, RUBY_TYPED_FREE_IMMEDIATELY
};

static VALUE state_alloc(VALUE klass) {
  ra_state *st;
  VALUE obj = TypedData_Make_Struct(klass, ra_state, &state_type, st);
  st->entry_point = Qnil;
  st->inner_entry = Qnil;
  st->handle = -1;
  return obj;
}

ra_state *ra_state_of(VALUE state) {
  ra_state *st;
  TypedData_Get_Struct(state, ra_state, &state_type, st);
  return st;
}

int ra_state_p(VALUE object) {
  return rb_typeddata_is_kind_of(object, &state_type);
}

/* Trace::State.current keeps each fiber's state under this key in the fiber's own storage. */
ra_state *ra_state_current(void) {
  VALUE state = ra_state_current_object();
  return NIL_P(state) ? NULL : ra_state_of(state);
}

VALUE ra_state_current_object(void) {
  return rb_thread_local_aref(rb_thread_current(), id_state_key);
}

static void roll(ra_state *st) {
  st->uuid = 0;
  st->stamped = 0;
  st->step = 0;
  st->path_hash = 0;
  st->gem_run = 0;
}

/* Twice the depth. 0 when the system has no memory for it, and the tree is then as deep as it was.
 * The memory is the system's and not Ruby's: Ruby's allocator raises NoMemoryError, which nothing
 * in the recorder catches, into the call being recorded. */
static int deepen(ra_state *st) {
  size_t cap = st->cap ? st->cap * 2 : 32;
  uint64_t *hashes = ra_realloc(st->hashes, cap * sizeof(uint64_t));
  if (!hashes) return 0;
  st->hashes = hashes;

  long *gem_runs = ra_realloc(st->gem_runs, cap * sizeof(long));
  if (!gem_runs) return 0;
  st->gem_runs = gem_runs;
  st->cap = cap;
  return 1;
}

/* Whether the tree can take one more call. Asked before anything is changed for the call, so that
 * a call there is no room for is left to Ruby, or refused, with the tree as it was. */
int ra_state_room(ra_state *st) {
  return st->depth < st->cap || deepen(st);
}

/* The caller has asked ra_state_room. */
void ra_state_push(ra_state *st, uint64_t key, int gem) {
  st->hashes[st->depth] = st->path_hash;
  st->gem_runs[st->depth] = st->gem_run;
  st->depth++;
  st->path_hash = ra_state_fold(st->path_hash, key);
  st->gem_run = gem ? st->gem_run + 1 : 0;
}

/* Call exit: restore the caller's path hash, and when the tree fully unwinds start afresh. An extra
 * pop on an empty stack leaves a clean state. */
void ra_state_pop(ra_state *st) {
  if (st->depth > 0) {
    st->depth--;
    st->path_hash = st->hashes[st->depth];
    st->gem_run = st->gem_runs[st->depth];
  } else {
    st->path_hash = 0;
    st->gem_run = 0;
  }
  if (st->depth == 0) roll(st);
}

/* The frame is opaque here: an Integer is the key itself, and anything else is asked for its hash. */
static uint64_t key_of(VALUE frame) {
  return (uint64_t)(FIXNUM_P(frame) ? FIX2LONG(frame) : NUM2LONG(rb_hash(frame)));
}

/* Call entry: fold this call's frame into the path and return [uuid, step] for the record. A new tree
 * is given the next number. `gem:` says the call is into an included gem. */
static VALUE state_enter(int argc, VALUE *argv, VALUE self) {
  ra_state *st = ra_state_of(self);
  VALUE frame, options, gem = Qfalse;
  rb_scan_args(argc, argv, "1:", &frame, &options);
  if (!NIL_P(options)) rb_get_kwargs(options, &id_gem, 0, 1, &gem);

  uint64_t key = key_of(frame);
  if (!ra_state_room(st)) rb_syserr_fail(ENOMEM, "runtime_analysis native: no memory for a deeper tree");
  if (st->uuid == 0) st->uuid = __atomic_add_fetch(&g_tree_sequence, 1, __ATOMIC_RELAXED);
  st->step++;
  ra_state_push(st, key, RTEST(gem));
  return rb_assoc_new(LONG2NUM(st->uuid), LONG2NUM(st->step));
}

static VALUE state_leave(VALUE self) {
  ra_state_pop(ra_state_of(self));
  return Qnil;
}

/* Whether a call into a gem is still within `depth` calls of the app's own code. With nothing in
 * flight there is no app code above, and the answer is no. */
static VALUE state_within_p(VALUE self, VALUE depth) {
  ra_state *st = ra_state_of(self);
  return (st->depth > 0 && st->gem_run < NUM2LONG(depth)) ? Qtrue : Qfalse;
}

static VALUE state_capturing_p(VALUE self) {
  return ra_state_of(self)->capturing ? Qtrue : Qfalse;
}

static VALUE capture_done(VALUE self) {
  ra_state_of(self)->capturing = 0;
  return Qnil;
}

/* True while the recorder is inside its own capture, so that a wrapped method it calls on the way
 * passes through untraced. */
static VALUE state_capture(VALUE self) {
  ra_state_of(self)->capturing = 1;
  return rb_ensure(rb_yield, Qnil, capture_done, self);
}

static VALUE state_path_hash(VALUE self) {
  return ULL2NUM(ra_state_of(self)->path_hash);
}

/* The path hash of the caller, or nil with no call in flight. */
static VALUE state_parent_hash(VALUE self) {
  ra_state *st = ra_state_of(self);
  return st->depth > 0 ? ULL2NUM(st->hashes[st->depth - 1]) : Qnil;
}

/* True with no call in flight: before a tree's first call and after its root has left. */
static VALUE state_idle_p(VALUE self) {
  return ra_state_of(self)->depth == 0 ? Qtrue : Qfalse;
}

/* How many calls are in flight, which is what the recorder puts the tree back to when it fails
 * part way through a call. */
static VALUE state_depth(VALUE self) {
  return SIZET2NUM(ra_state_of(self)->depth);
}

static VALUE state_gem_run(VALUE self) {
  return LONG2NUM(ra_state_of(self)->gem_run);
}

/* True the first time it is asked in each tree, for the entry row a tree gets with its first call. */
static VALUE state_first_record_p(VALUE self) {
  ra_state *st = ra_state_of(self);
  if (st->stamped) return Qfalse;
  st->stamped = 1;
  return Qtrue;
}

static VALUE state_entry_point(VALUE self) {
  return ra_state_of(self)->entry_point;
}

static VALUE state_set_entry_point(VALUE self, VALUE identity) {
  ra_state_of(self)->entry_point = identity;
  return identity;
}

static VALUE state_inner_entry(VALUE self) {
  return ra_state_of(self)->inner_entry;
}

static VALUE state_set_inner_entry(VALUE self, VALUE identity) {
  ra_state_of(self)->inner_entry = identity;
  return identity;
}

/* The number of the tree in flight, nil with none. */
static VALUE state_tree(VALUE self) {
  long uuid = ra_state_of(self)->uuid;
  return uuid ? LONG2NUM(uuid) : Qnil;
}

#ifdef RA_TESTING
/* For specs: the tree numbered next follows this one, so that a spec can record where a tree's
 * number stops fitting beside its step in the one Integer a Ruby wrapper is handed (fast.c). */
static VALUE testing_set_tree_number(VALUE self, VALUE number) {
  __atomic_store_n(&g_tree_sequence, NUM2LONG(number), __ATOMIC_RELAXED);
  return number;
}

void Init_ra_state_testing(VALUE mTesting) {
  rb_define_singleton_method(mTesting, "tree_number=", testing_set_tree_number, 1);
}
#endif

void Init_ra_state(VALUE mTrace) {
  VALUE cState = rb_define_class_under(mTrace, "State", rb_cObject);
  id_gem = rb_intern("gem");
  id_state_key = rb_intern("runtime_analysis_state");

  rb_define_alloc_func(cState, state_alloc);
  rb_define_method(cState, "enter", state_enter, -1);
  rb_define_method(cState, "leave", state_leave, 0);
  rb_define_method(cState, "within?", state_within_p, 1);
  rb_define_method(cState, "capturing?", state_capturing_p, 0);
  rb_define_method(cState, "capture", state_capture, 0);
  rb_define_method(cState, "path_hash", state_path_hash, 0);
  rb_define_method(cState, "parent_hash", state_parent_hash, 0);
  rb_define_method(cState, "idle?", state_idle_p, 0);
  rb_define_method(cState, "depth", state_depth, 0);
  rb_define_method(cState, "gem_run", state_gem_run, 0);
  rb_define_method(cState, "first_record?", state_first_record_p, 0);
  rb_define_method(cState, "entry_point", state_entry_point, 0);
  rb_define_method(cState, "entry_point=", state_set_entry_point, 1);
  rb_define_method(cState, "inner_entry", state_inner_entry, 0);
  rb_define_method(cState, "inner_entry=", state_set_inner_entry, 1);
  rb_define_method(cState, "tree", state_tree, 0);
}
