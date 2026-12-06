#ifndef RA_FAST_H
#define RA_FAST_H

#include "sink.h"
#include "state.h"

/* What the wrapper knows of each method it stands in front of, by registry id. `fast` says the
 * wrapper may record the method's calls itself. `hash_kw` marks a method with no keyword
 * parameters, which is handed any keywords as a Hash. `probe` marks a method the probe names, whose
 * values Ruby writes. `ivarc` is how many ivars the method's source writes that the wrapper reads
 * back when a call returns, their names in ra_ivars. Both sit in the padding, so a method that
 * writes none costs one byte test. Touched only under the GVL. */
#define RA_IVARS_MAX 8
typedef struct { uint8_t fast; uint8_t hash_kw; uint8_t probe; uint8_t ivarc; uint64_t salt; } ra_method;
typedef struct { ID names[RA_IVARS_MAX]; } ra_ivars;

extern int        ra_fast;          /* the wrapper may write a repeated call's rows itself */
extern ra_method *ra_methods;
extern size_t     ra_methods_cap;
extern ra_ivars  *ra_ivar_names;    /* by registry id, beside ra_methods and as long */
extern int64_t    ra_fast_rows;     /* calls written without Ruby, for Native.stats */
extern int64_t    ra_slow_calls;    /* calls handed to the Ruby recorder, for Native.stats */

static inline int ra_fast_method(long id) {
  return ra_fast && (size_t)id < ra_methods_cap && ra_methods[id].fast;
}

/* A method named by the probe, whose arguments Ruby reads at every tier. */
static inline int ra_probed_method(long id) {
  return (size_t)id < ra_methods_cap && ra_methods[id].probe;
}

/* Where a call was made from. Finding it walks the caller's frame, so it is read the first time
 * it is asked for, and a call that adaptive mode skips never asks. For the C wrapper it is the Ruby
 * frame running, and for a wrapper written in Ruby, `above` set, the frame above the wrapper's. */
typedef struct { const char *file; int line; int read; int above; } ra_site;

int ra_site_above(ra_site *site);

static inline int ra_site_known(ra_site *site) {
  if (!site->read) {
    site->read = 1;
    if (site->above) return ra_site_above(site);
    if ((site->file = rb_sourcefile())) site->line = rb_sourceline();
  }
  return site->file != NULL;
}

uint64_t ra_frame_key(long id, VALUE receiver);
VALUE    ra_fast_call(ra_state *st, long id, ra_site *from, int argc, VALUE *argv, VALUE self);
void     ra_fast_remember(ra_state *st, const char *file, int line);
void     ra_fast_forget(sink *s);
void     ra_fast_start(VALUE gate, int fast);
void     Init_ra_fast(VALUE mWrapper);
#ifdef RA_TESTING
void     Init_ra_fast_testing(VALUE mTesting);
#endif

#endif
