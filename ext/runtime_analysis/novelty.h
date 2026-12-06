#ifndef RA_NOVELTY_H
#define RA_NOVELTY_H

#include <ruby.h>
#include <stdint.h>

/* Adaptive mode's gate: which calls are worth recording. A route seen for the first time is kept,
 * and a repeat is kept once in every `resample` repeats. Ruby sees it as Trace::Novelty. It is in C
 * because the wrapper asks it on every call, and most of its answers are no. */
typedef struct {
  uint64_t *seen;      /* the routes met, by path hash; 0 marks an empty slot */
  size_t    cap, count;
  long      resample;
  long      since;     /* repeats since a call was last kept */
  long      recorded, skipped;
} ra_novelty;

void        Init_ra_novelty(VALUE mTrace);
ra_novelty *ra_novelty_of(VALUE novelty);   /* raises TypeError for anything else */
int         ra_novelty_keep(ra_novelty *gate, uint64_t path_hash);

#endif
