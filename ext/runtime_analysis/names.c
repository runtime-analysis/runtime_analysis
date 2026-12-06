#include "names.h"
#include <string.h>

static size_t name_home(VALUE key) {
  return (size_t)(((uint64_t)key * 0x9E3779B97F4A7C15ULL) >> 32) & (RA_NAME_SLOTS - 1);
}

/* Entries are only ever cleared all together, so the first empty slot ends the search. */
int64_t ra_names_find(const ra_name *names, VALUE key) {
  size_t home = name_home(key);
  for (size_t i = 0; i < RA_NAME_PROBES; i++) {
    const ra_name *e = &names[(home + i) & (RA_NAME_SLOTS - 1)];
    if (e->key == key) return e->id;
    if (e->key == 0) return -1;
  }
  return -1;
}

/* Into the first empty slot in reach, else over the entry in the key's own slot, which is then asked
 * of Ruby again when it is next met. */
void ra_names_store(ra_name *names, VALUE key, int64_t id) {
  size_t home = name_home(key);
  ra_name *e = &names[home];
  for (size_t i = 0; i < RA_NAME_PROBES; i++) {
    ra_name *probe = &names[(home + i) & (RA_NAME_SLOTS - 1)];
    if (probe->key == 0 || probe->key == key) { e = probe; break; }
  }
  e->key = key;
  e->id = id;
}

/* The objects whose addresses are keys. Marking them, not as movable, keeps each alive and in place,
 * so an address cannot come to mean another object. The count is capped, and a program that makes
 * classes without end has the rest of them named by Ruby each time. */
#define RA_KEPT_SLOTS 32768
#define RA_KEPT_MOST (RA_KEPT_SLOTS / 2)

static VALUE  g_kept[RA_KEPT_SLOTS];
static size_t g_kept_count = 0;
static VALUE  g_keeper = Qnil;

static void keeper_mark(void *unused) {
  (void)unused;
  if (g_kept_count == 0) return;
  for (size_t i = 0; i < RA_KEPT_SLOTS; i++) {
    if (g_kept[i]) rb_gc_mark(g_kept[i]);
  }
}

static const rb_data_type_t keeper_type = {
  "RuntimeAnalysis::Native::Kept",
  { keeper_mark, NULL, NULL, },
  0, 0, RUBY_TYPED_FREE_IMMEDIATELY
};

int ra_keep(VALUE object) {
  if (SPECIAL_CONST_P(object)) return 1;

  size_t at = (size_t)(((uint64_t)object * 0x9E3779B97F4A7C15ULL) >> 32) & (RA_KEPT_SLOTS - 1);
  while (g_kept[at]) {
    if (g_kept[at] == object) return 1;
    at = (at + 1) & (RA_KEPT_SLOTS - 1);
  }
  if (g_kept_count >= RA_KEPT_MOST) return 0;
  g_kept[at] = object;
  g_kept_count++;
  return 1;
}

void ra_keep_none(void) {
  memset(g_kept, 0, sizeof(g_kept));
  g_kept_count = 0;
}

void Init_ra_names(void) {
  g_keeper = TypedData_Wrap_Struct(rb_cObject, &keeper_type, g_kept);
  rb_gc_register_address(&g_keeper);
}
