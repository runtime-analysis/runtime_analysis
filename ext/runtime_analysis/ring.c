#include "sink.h"
#include <errno.h>
#include <poll.h>
#include <sched.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* The ring between a recording thread and its writer. The thread packs each row into the words it
 * uses and pushes it without ever waiting, and the writer thread takes rows a batch at a time,
 * turns them into text and writes them. */

/* How many of a slot's fixed fields each kind of row uses. */
static const int REC_USED[] = { 0, CALL_FIELDS, 0, 4, 2, 7, 2, PATH_FIELDS, 3, 2, 6, 2 };

static int named_values(int kind) { return kind == SLOT_KWARGS || kind == SLOT_IVARS; }
static int has_string(int kind) { return kind == SLOT_DICT || kind == SLOT_ROLL; }
static int has_tail(const slot *sl) {
  return sl->kind == SLOT_RETURN || named_values(sl->kind) || (sl->kind == SLOT_CALL && sl->tier != 0);
}
static int has_oids(const slot *sl) { return !(sl->kind == SLOT_CALL && sl->tier == 2); }

/* Writes the row for a slot into `row`, which has room for RA_ROW_MAX words. Returns its length. */
static size_t pack_row(const slot *sl, uint64_t *row) {
  size_t n = 1;
  uint64_t header = sl->kind;
  for (int i = 0; i < REC_USED[sl->kind]; i++) row[n++] = (uint64_t)sl->rec[i];
  if (has_string(sl->kind)) {
    row[n++] = (uint64_t)sl->dict_id;
    row[n++] = (uint64_t)(uintptr_t)sl->dict_str.ptr;
    row[n++] = (uint64_t)sl->dict_str.len;
  }
  if (has_tail(sl)) {
    header |= RA_ROW_TAIL;
    row[n++] = (uint64_t)sl->tier;
    row[n++] = (uint64_t)sl->argc;
    row[n++] = (uint64_t)sl->argn;
    row[n++] = (uint64_t)sl->recv_oid;
    for (int i = 0; i < sl->argn; i++) row[n++] = (uint64_t)sl->args[i];
    if (has_oids(sl)) for (int i = 0; i < sl->argn; i++) row[n++] = (uint64_t)sl->arg_oids[i];
    if (named_values(sl->kind)) for (int i = 0; i < sl->argn; i++) row[n++] = (uint64_t)sl->kw_names[i];
  }
  row[0] = header | ((uint64_t)n << RA_ROW_SHIFT);
  return n;
}

/* The slot a row was packed from, with the fields the row's kind uses filled in. Only the kinds
 * that are not formatted from their words come here, and none of those has a tail. */
static void unpack_row(const uint64_t *row, slot *sl) {
  size_t n = 1;
  memset(sl, 0, offsetof(slot, args));
  sl->kind = (uint8_t)(row[0] & 0xff);
  for (int i = 0; i < REC_USED[sl->kind]; i++) sl->rec[i] = (int64_t)row[n++];
  if (has_string(sl->kind)) {
    sl->dict_id = (int64_t)row[n++];
    sl->dict_str.ptr = (char *)(uintptr_t)row[n++];
    sl->dict_str.len = (long)row[n++];
  }
}

/* A row may run off the end of the ring and carry on from its start. */
static void ring_write(sink *s, const uint64_t *row, size_t n) {
  size_t first = s->cap - s->head < n ? s->cap - s->head : n;
  memcpy(s->words + s->head, row, first * sizeof(uint64_t));
  memcpy(s->words, row + first, (n - first) * sizeof(uint64_t));
}

void ra_ring_read(const sink *s, size_t at, uint64_t *row, size_t n) {
  size_t first = s->cap - at < n ? s->cap - at : n;
  memcpy(row, s->words + at, first * sizeof(uint64_t));
  memcpy(row + first, s->words, (n - first) * sizeof(uint64_t));
}

/* The rows the drain thread takes for each time it takes the lock. The recorder takes the lock for
 * every row, and the drain thread waits its turn behind it, so a small batch spends its time
 * waiting: at 256 rows a tier 3 call and its return took 240 ns to write, and at 8,192 they take 120. */
#define RA_DRAIN_BATCH 8192
#define RA_GATHER_NS 2000000L   /* 2ms: long enough to gather a burst, short enough to read as now */

/* The gather is a timed wait on a condition, so that a producer filling the ring can end it. It is
 * measured on the monotonic clock, which a step in wall-clock time cannot stretch. macOS has no way
 * to put a condition on that clock and has a relative wait instead. Called with the lock held. */
void ra_gather_init(pthread_cond_t *gather) {
#ifdef __APPLE__
  pthread_cond_init(gather, NULL);
#else
  pthread_condattr_t monotonic;
  pthread_condattr_init(&monotonic);
  pthread_condattr_setclock(&monotonic, CLOCK_MONOTONIC);
  pthread_cond_init(gather, &monotonic);
  pthread_condattr_destroy(&monotonic);
#endif
}

static void gather_wait(sink *s) {
#ifdef __APPLE__
  struct timespec wait = { 0, RA_GATHER_NS };
  pthread_cond_timedwait_relative_np(&s->gather, &s->mu, &wait);
#else
  struct timespec until;
  clock_gettime(CLOCK_MONOTONIC, &until);
  until.tv_nsec += RA_GATHER_NS;
  if (until.tv_nsec >= 1000000000L) { until.tv_sec++; until.tv_nsec -= 1000000000L; }
  pthread_cond_timedwait(&s->gather, &s->mu, &until);
#endif
}

/* The text of a batch's calls, returns and keywords gathers here and is written in one go: when the
 * batch ends, when the buffer is nearly full, and before any other kind of row, so the file keeps
 * the rows in order. */
#define RA_OUT_BYTES (64 * 1024)

static size_t flush_rows(sink *s, const char *out, size_t fill) {
  if (fill == 0 || !s->file) return 0;
  s->bytes_written += (int64_t)fwrite(out, 1, fill, s->file);
  ra_note_io_error(s);
  return 0;
}

/* The rows of a batch, as far as the first that makes no sense. `fill` is left at the text that is
 * ready in `out` and not yet written. */
static size_t drain_batch(sink *s, size_t at, size_t batch, char *out, size_t *fill) {
  size_t taken = 0;
  uint64_t row[RA_ROW_MAX];
  slot sl;
  for (size_t i = 0; i < batch; i++) {
    size_t start = (at + taken) % s->cap;
    size_t n = (size_t)(s->words[start] >> RA_ROW_SHIFT);
    RA_GUARD(s, n >= 1 && n <= RA_ROW_MAX && (s->words[start] & 0xff) <= SLOT_LAST, 0);
    ra_ring_read(s, start, row, n);
    taken += n;

    if (ra_formatted((int)(row[0] & 0xff))) {
      if (*fill + RA_ROW_TEXT_MAX > RA_OUT_BYTES) *fill = flush_rows(s, out, *fill);
      char *end = ra_format_row(row, out + *fill);
      RA_GUARD(s, end != NULL, 0);
      *fill = (size_t)(end - out);
      continue;
    }
    *fill = flush_rows(s, out, *fill);
    unpack_row(row, &sl);
    ra_consume_slot(s, &sl);   /* may set s->disabled via a guard */
  }
  return taken;
}

/* Writes out `batch` rows starting at word `at`, with the lock released. The producer only writes
 * into the free words after head, and it cannot reach these while they are still counted as used,
 * so they are ours until the count gives them back. Returns the words the rows took, or 0 when a
 * row makes no sense and the sink has been disabled: the rows that came before that one in the
 * batch are sound, and are written all the same. */
size_t ra_drain_rows(sink *s, size_t at, size_t batch, char *out) {
  size_t fill = 0;
  size_t taken = drain_batch(s, at, batch, out, &fill);
  flush_rows(s, out, fill);
  return taken;
}

void *ra_consumer_main(void *arg) {
  sink *s = (sink *)arg;
  char *out = ra_malloc(RA_OUT_BYTES);
  if (!out) {   /* no buffer to write calls from: disable the sink and leave the host running */
    pthread_mutex_lock(&s->mu);
    s->disabled = 1;
    pthread_mutex_unlock(&s->mu);
    return NULL;
  }
  if (s->hold) {
    ra_hold_main(s, out);
    free(out);
    return NULL;
  }
  for (;;) {
    pthread_mutex_lock(&s->mu);
    while (s->rows == 0 && s->running && !s->disabled) {
      pthread_cond_wait(&s->not_empty, &s->mu);
    }
    if (s->disabled || (s->rows == 0 && !s->running)) {
      pthread_mutex_unlock(&s->mu);
      break;
    }

    /* A recorder that makes a row every few microseconds would otherwise find us caught up after each
     * one: woken, one row written, flushed, asleep again, which is a trip into the kernel on both
     * threads for every row. So with only a little waiting, give the burst a moment to gather. The
     * ring holds far more than arrives in that time, and at close there is nothing to wait for. */
    if (s->running && s->rows < RA_DRAIN_BATCH) {
      s->gathering = 1;
      gather_wait(s);
      s->gathering = 0;
    }

    /* One lock per batch instead of one per row keeps the producer's trylock from colliding with us.
     * The batch is capped so that a full ring gets room back before it has all been written. */
    size_t at = s->tail;
    size_t batch = s->rows < RA_DRAIN_BATCH ? s->rows : RA_DRAIN_BATCH;
    long stall = ra_testing_stall_asked(s);
    pthread_mutex_unlock(&s->mu);

    ra_testing_stall(s, stall);
    size_t taken = ra_drain_rows(s, at, batch, out);

    pthread_mutex_lock(&s->mu);
    s->tail = (at + taken) % s->cap;
    s->used -= taken;
    s->rows -= batch;
    int caught_up = (s->rows == 0);
    /* An empty ring starts again from its first word. A stream that keeps up then only ever
     * touches the start of its ring, and the rest stays memory the system has not had to find. */
    if (s->used == 0) s->head = s->tail = 0;
    pthread_mutex_unlock(&s->mu);

    /* Once the queue is drained, push buffered writes to disk so a long-running host's recent records
     * are visible now, not only at buffer-full/rotate/close. Flushed after the unlock (never under
     * s->mu, which the GVL-holding producer also takes) and only by this single consumer thread, so
     * reading s->file/s->disabled here is race-free and cannot collide with a roll. During a burst
     * rows stay above 0, so this costs nothing until the app pauses. */
    if (caught_up && s->file && !s->disabled) {
      fflush(s->file);
      ra_note_io_error(s);
    }
  }
  if (s->file) fflush(s->file);
  free(out);
  return NULL;
}


/* The producer holds the GVL, and a producer that waited would stop every Ruby thread. So a row
 * that cannot go onto the ring is dropped and counted. A dropped call is a gap in its tree's steps,
 * which a reader can see. A dropped dictionary entry leaves later rows naming an id that reads as
 * an empty label. Ruby is given the count. A disabled sink drops everything the same way.
 *
 * For the same reason the producer does not wait for the ring's lock. It tries the lock, yields
 * and tries again for RA_LOCK_BUDGET_NS, and then drops the row. The writer holds the lock twice
 * for each batch and for a few instructions each time, so the budget is only reached when the
 * writer has been descheduled while holding it. The time is read from the monotonic clock, which a
 * step in wall-clock time cannot stretch. macOS has no pthread_mutex_timedlock, hence the loop. */
#define RA_LOCK_BUDGET_NS 50000L   /* 50 microseconds */

#ifdef RA_TESTING
/* For specs that compare two recordings row for row: the producer waits for the lock, so that
 * which rows are written does not depend on when the machine ran the writer. */
static int ra_patient;
#endif

static int ra_timedlock(pthread_mutex_t *m) {
  if (pthread_mutex_trylock(m) == 0) return 0;   /* fast path: uncontended */
#ifdef RA_TESTING
  if (ra_patient) return pthread_mutex_lock(m);
#endif

  struct timespec now, deadline;
  clock_gettime(CLOCK_MONOTONIC, &deadline);
  deadline.tv_nsec += RA_LOCK_BUDGET_NS;
  if (deadline.tv_nsec >= 1000000000L) { deadline.tv_sec++; deadline.tv_nsec -= 1000000000L; }

  for (;;) {
    sched_yield();
    if (pthread_mutex_trylock(m) == 0) return 0;
    clock_gettime(CLOCK_MONOTONIC, &now);
    if (now.tv_sec > deadline.tv_sec ||
        (now.tv_sec == deadline.tv_sec && now.tv_nsec >= deadline.tv_nsec)) {
      return ETIMEDOUT;
    }
  }
}

void ra_push_slot(sink *s, slot *sl) {
  if (s->hold && ra_hold_defines(s, sl)) return;

  uint64_t row[RA_ROW_MAX];
  size_t n = pack_row(sl, row);

  /* Counted whether or not the ring has room, so that the largest says what a ring would need. */
  if (s->hold && (s->request_words += (int64_t)n) > s->largest_words) s->largest_words = s->request_words;

  if (ra_timedlock(&s->mu) != 0) {   /* couldn't take the ring within budget: drop, never block the GVL */
    __atomic_fetch_add(&s->dropped, 1, __ATOMIC_RELAXED);
    free(sl->dict_str.ptr);
    return;
  }
  int full = s->cap - s->used < n && !ra_hold_room(s, n);
  if (s->disabled || full) {
    /* A held request's drops are counted with it, and reach the total only if it is kept. */
    if (s->hold && !s->disabled) s->held_dropped++;
    else __atomic_fetch_add(&s->dropped, 1, __ATOMIC_RELAXED);
    pthread_mutex_unlock(&s->mu);
    free(sl->dict_str.ptr);   /* NULL for records; the owned copy for dict/roll, so a drop can't leak */
    return;
  }
  /* The consumer sleeps only on an empty ring, so that is the only time it needs waking. One that
   * holds sleeps until it is told to keep a request. */
  int wake = !s->hold && s->rows == 0;
  ring_write(s, row, n);
  s->head = (s->head + n) % s->cap;
  s->used += n;
  s->rows++;
  if (s->hold) {
    s->held_words += n;
    s->held_rows++;
  }
  if (wake) pthread_cond_signal(&s->not_empty);
  /* Filling fast: end the consumer's wait. It is asked once, by clearing the flag, and the flag is
   * only ever read and written under the lock, so the request cannot fall between its check and
   * its wait. */
  if (s->gathering && s->used >= s->cap / 2) {
    s->gathering = 0;
    pthread_cond_signal(&s->gather);
  }
  pthread_mutex_unlock(&s->mu);
}


/* ------------------------------------------------------------- test hooks */

#ifdef RA_TESTING
/* What a spec asked the consumer to wait before its next batch, asked once. Called with the lock
 * held; the wait itself is made with the lock released. */
long ra_testing_stall_asked(sink *s) {
  long ms = s->test_stall_ms;
  s->test_stall_ms = 0;
  return ms;
}

/* The wait ends when the stream is closed, so that a spec can ask for one longer than any machine
 * takes over its rows and not pay for it. */
void ra_testing_stall(sink *s, long ms) {
  struct timespec tick = { 0, 1000000L };
  for (long waited = 0; waited < ms; waited++) {
    pthread_mutex_lock(&s->mu);
    int closing = !s->running;
    pthread_mutex_unlock(&s->mu);
    if (closing) return;
    nanosleep(&tick, NULL);
  }
}

/* For specs: takes a sink's lock on another thread and returns once that thread has it, so that a
 * spec can show the producer drops a row and does not wait. The thread lets go when it is told to.
 * It also lets go after `ms`, so that a producer which did wait fails its spec and does not freeze
 * it: the producer holds the GVL, and nothing in Ruby could time it out. */
static pthread_mutex_t ra_hold_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ra_hold_taken = PTHREAD_COND_INITIALIZER;
static pthread_t ra_hold_holder;
static int ra_hold_held, ra_hold_release;
static int ra_hold_started;   /* a holder was started and has not been joined: only then is there one to join */

struct ra_hold_arg { sink *s; long ms; };
static void *ra_hold_thread(void *p) {
  struct ra_hold_arg *a = (struct ra_hold_arg *)p;
  struct timespec tick = { 0, 1000000L };
  pthread_mutex_lock(&a->s->mu);
  pthread_mutex_lock(&ra_hold_mu);
  ra_hold_held = 1;
  pthread_cond_signal(&ra_hold_taken);
  for (long waited = 0; !ra_hold_release && waited < a->ms; waited++) {
    pthread_mutex_unlock(&ra_hold_mu);
    nanosleep(&tick, NULL);
    pthread_mutex_lock(&ra_hold_mu);
  }
  ra_hold_held = 0;
  pthread_mutex_unlock(&ra_hold_mu);
  pthread_mutex_unlock(&a->s->mu);
  free(a);
  return NULL;
}

/* Has the consumer wait `ms`, or until the stream is closed, before it writes its next batch, with
 * the ring's lock released, so a spec can fill the ring and count exactly what fits. */
static VALUE testing_stall_writer(VALUE self, VALUE stream, VALUE ms) {
  sink *s = ra_sink_of(stream);
  pthread_mutex_lock(&s->mu);
  s->test_stall_ms = NUM2LONG(ms);
  pthread_mutex_unlock(&s->mu);
  return Qnil;
}

static VALUE testing_ring_head(VALUE self, VALUE stream) {
  sink *s = ra_sink_of(stream);
  pthread_mutex_lock(&s->mu);
  size_t head = s->head;
  pthread_mutex_unlock(&s->mu);
  return SIZET2NUM(head);
}

static VALUE testing_hold_lock(VALUE self, VALUE stream, VALUE ms) {
  sink *s = ra_sink_of(stream);
  struct ra_hold_arg *a = ra_malloc(sizeof(*a));
  if (!a) return Qnil;
  a->s = s;
  a->ms = NUM2LONG(ms);
  ra_hold_release = 0;
  if (ra_thread_create(&ra_hold_holder, NULL, ra_hold_thread, a) != 0) { free(a); return Qnil; }
  ra_hold_started = 1;
  pthread_mutex_lock(&ra_hold_mu);
  while (!ra_hold_held) pthread_cond_wait(&ra_hold_taken, &ra_hold_mu);
  pthread_mutex_unlock(&ra_hold_mu);
  return Qnil;
}

static VALUE testing_lock_held(VALUE self) {
  pthread_mutex_lock(&ra_hold_mu);
  int held = ra_hold_held;
  pthread_mutex_unlock(&ra_hold_mu);
  return held ? Qtrue : Qfalse;
}

static VALUE testing_release_lock(VALUE self) {
  if (!ra_hold_started) return Qnil;
  ra_hold_started = 0;
  pthread_mutex_lock(&ra_hold_mu);
  ra_hold_release = 1;
  pthread_mutex_unlock(&ra_hold_mu);
  pthread_join(ra_hold_holder, NULL);
  return Qnil;
}

static VALUE testing_set_patient(VALUE self, VALUE on) {
  ra_patient = RTEST(on) ? 1 : 0;
  return on;
}

/* Whether this build aborts on a broken invariant, where the one a program is recorded with
 * disables the stream: the examples of the second cannot run on the first. */
static VALUE testing_aborts_on_invariant_p(VALUE self) {
#ifdef RA_ABORT_ON_INVARIANT
  return Qtrue;
#else
  return Qfalse;
#endif
}

void Init_ra_ring_testing(VALUE mTesting) {
  rb_define_singleton_method(mTesting, "aborts_on_invariant?", testing_aborts_on_invariant_p, 0);
  rb_define_singleton_method(mTesting, "patient=", testing_set_patient, 1);
  rb_define_singleton_method(mTesting, "hold_lock", testing_hold_lock, 2);
  rb_define_singleton_method(mTesting, "lock_held?", testing_lock_held, 0);
  rb_define_singleton_method(mTesting, "release_lock", testing_release_lock, 0);
  rb_define_singleton_method(mTesting, "stall_writer", testing_stall_writer, 2);
  rb_define_singleton_method(mTesting, "ring_head", testing_ring_head, 1);
}
#endif
