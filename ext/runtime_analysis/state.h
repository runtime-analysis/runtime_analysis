#ifndef RA_STATE_H
#define RA_STATE_H

#include <ruby.h>
#include <stdint.h>

/* The call tree in flight on one fiber: the route from the tree's root to the current call as a
 * rolling hash, the tree's number, and a step that orders the calls within it. The wrapper reads and
 * updates this on every recorded call, so it is a C struct, and Ruby sees it as Trace::State. */
typedef struct {
  long      uuid;        /* 0 while no tree is in flight */
  long      step;
  uint64_t  path_hash;
  long      gem_run;     /* calls into included gems in flight since the last call of the app's own */
  int       stamped;     /* the tree's entry row has been asked for */
  int       capturing;   /* the recorder is inside its own capture */
  VALUE     entry_point;
  VALUE     inner_entry; /* the request or job running inside the entry point, or nil */
  uint64_t *hashes;      /* the path hash of each caller, innermost last */
  long     *gem_runs;
  size_t    depth, cap;

  /* What the wrapper's fast path goes by. `handle` is the sink this fiber's thread writes to, good
   * while `epoch` is the current one. The `last_` fields are the call row most recently handed to a
   * sink from this fiber, which is how the wrapper learns what the Ruby path wrote for a call. */
  long          handle;
  unsigned long epoch;
  long          last_handle;
  int64_t       last_step, last_path_id, last_file_id;

  /* Adaptive mode: the wrapper has asked the gate about the call on route `kept_hash` and been told
   * to keep it. Ruby, if the call turns out to be its to record, is given that answer. */
  int           kept;
  uint64_t      kept_hash;
} ra_state;

/* Keeps the rolling hash a machine integer however deep the stack gets. */
#define RA_HASH_MASK ((1ULL << 62) - 1)
#define RA_HASH_MULTIPLIER 1000003ULL

static inline uint64_t ra_state_fold(uint64_t path_hash, uint64_t key) {
  return ((path_hash * RA_HASH_MULTIPLIER) ^ key) & RA_HASH_MASK;
}

void      Init_ra_state(VALUE mTrace);
#ifdef RA_TESTING
void      Init_ra_state_testing(VALUE mTesting);
#endif
ra_state *ra_state_of(VALUE state);
int       ra_state_p(VALUE object);   /* whether it is a Trace::State */
ra_state *ra_state_current(void);   /* this fiber's state, or NULL before it has one */
VALUE     ra_state_current_object(void);   /* the same as Ruby holds it, or nil */
int       ra_state_room(ra_state *st);
void      ra_state_push(ra_state *st, uint64_t key, int gem);
void      ra_state_pop(ra_state *st);

#endif
