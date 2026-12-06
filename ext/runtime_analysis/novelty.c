#include "novelty.h"
#include "state.h"
#include "os.h"

#define RA_SEEN_START 1024   /* a power of two, as every size the table grows to is */

static void novelty_free(void *ptr) {
  ra_novelty *gate = ptr;
  free(gate->seen);
  xfree(gate);
}

static size_t novelty_memsize(const void *ptr) {
  return sizeof(ra_novelty) + ((const ra_novelty *)ptr)->cap * sizeof(uint64_t);
}

static const rb_data_type_t novelty_type = {
  "RuntimeAnalysis::Trace::Novelty",
  { NULL, novelty_free, novelty_memsize, },
  0, 0, RUBY_TYPED_FREE_IMMEDIATELY
};

static VALUE novelty_alloc(VALUE klass) {
  ra_novelty *gate;
  VALUE obj = TypedData_Make_Struct(klass, ra_novelty, &novelty_type, gate);
  gate->resample = 64;
  return obj;
}

ra_novelty *ra_novelty_of(VALUE novelty) {
  ra_novelty *gate;
  TypedData_Get_Struct(novelty, ra_novelty, &novelty_type, gate);
  return gate;
}

/* A route is stored as its hash, and no stored hash may be 0, the empty slot. */
static uint64_t stored(uint64_t path_hash) {
  return path_hash ? path_hash : 0x9E3779B97F4A7C15ULL;
}

static size_t home(uint64_t key, size_t cap) {
  return (size_t)((key * 0x9E3779B97F4A7C15ULL) >> 20) & (cap - 1);
}

static void place(uint64_t *seen, size_t cap, uint64_t key) {
  size_t at = home(key, cap);
  while (seen[at]) at = (at + 1) & (cap - 1);
  seen[at] = key;
}

/* Twice the room. 0 when the system has no memory for it, and the table is then as it was. */
static int grow(ra_novelty *gate) {
  size_t cap = gate->cap ? gate->cap * 2 : RA_SEEN_START;
  uint64_t *seen = ra_calloc(cap, sizeof(uint64_t));
  if (!seen) return 0;

  for (size_t i = 0; i < gate->cap; i++) {
    if (gate->seen[i]) place(seen, cap, gate->seen[i]);
  }
  free(gate->seen);
  gate->seen = seen;
  gate->cap = cap;
  return 1;
}

static int met(const ra_novelty *gate, uint64_t key) {
  if (!gate->cap) return 0;
  for (size_t at = home(key, gate->cap); gate->seen[at]; at = (at + 1) & (gate->cap - 1)) {
    if (gate->seen[at] == key) return 1;
  }
  return 0;
}

/* True the first time a route is met. The table is kept under half full, and is asked to grow only
 * for a route it does not hold, so the routes it remembers are skipped as before while there is no
 * memory for another. A route there is no memory to remember is new every time it is met: its calls
 * are all kept, which is more than was asked for and never less, and nothing is raised into the
 * program being recorded. */
static int novel(ra_novelty *gate, uint64_t key) {
  if (met(gate, key)) return 0;
  if (gate->count * 2 >= gate->cap && !grow(gate)) return 1;

  place(gate->seen, gate->cap, key);
  gate->count++;
  return 1;
}

int ra_novelty_keep(ra_novelty *gate, uint64_t path_hash) {
  int fresh = novel(gate, stored(path_hash));
  gate->since = fresh ? 0 : gate->since + 1;
  if (fresh || gate->since >= gate->resample) {
    gate->since = 0;
    gate->recorded++;
    return 1;
  }
  gate->skipped++;
  return 0;
}

/* A route is an Integer, the path hash. Anything else is asked for its hash. */
static uint64_t route_of(VALUE route) {
  return (uint64_t)(FIXNUM_P(route) ? FIX2LONG(route) : NUM2LONG(rb_hash(route)));
}

/* The wrapper asks about a call before it knows whether it can record the call itself. When it
 * cannot, Ruby records it and asks again here, and is given the answer the wrapper had: the call is
 * counted once. */
static VALUE novelty_record_p(VALUE self, VALUE route) {
  uint64_t path_hash = route_of(route);
  ra_state *st = ra_state_current();
  if (st && st->kept && st->kept_hash == path_hash) {
    st->kept = 0;
    return Qtrue;
  }
  return ra_novelty_keep(ra_novelty_of(self), path_hash) ? Qtrue : Qfalse;
}

static VALUE novelty_set_resample(VALUE self, VALUE resample) {
  ra_novelty_of(self)->resample = NUM2LONG(resample);
  return resample;
}

static VALUE novelty_recorded(VALUE self) {
  return LONG2NUM(ra_novelty_of(self)->recorded);
}

static VALUE novelty_skipped(VALUE self) {
  return LONG2NUM(ra_novelty_of(self)->skipped);
}

void Init_ra_novelty(VALUE mTrace) {
  VALUE cNovelty = rb_define_class_under(mTrace, "Novelty", rb_cObject);

  rb_define_alloc_func(cNovelty, novelty_alloc);
  rb_define_method(cNovelty, "record?", novelty_record_p, 1);
  rb_define_method(cNovelty, "resample=", novelty_set_resample, 1);
  rb_define_method(cNovelty, "recorded", novelty_recorded, 0);
  rb_define_method(cNovelty, "skipped", novelty_skipped, 0);
}
