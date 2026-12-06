#include "sink.h"
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* no-unit-test: covered by lib/runtime_analysis/native/held_sink_spec.rb.
 *
 * A stream that holds. Its rows wait on the ring and its writer sleeps. Ruby ends each request by
 * discarding what the ring holds of it, which moves the head back and writes nothing, or by keeping
 * it, and the writer then writes those rows as a segment of their own.
 *
 * A kept segment has to read by itself, and the strings and paths its rows name were mostly defined
 * during earlier requests that were discarded. So definitions never go on the ring. They are kept
 * for the life of the stream, and the writer puts the ones a kept request names at the top of its
 * segment. The segment is written beside its name and renamed when it is whole, so a file a reader
 * finds under a segment's name is a finished one.
 *
 * A request larger than the ring loses its oldest rows, since the end of a failed request is what
 * says why it failed. While a kept request waits to be written its rows cannot be given up, and the
 * request after it then loses its newest rows, as a stream that does not hold does. */

#define RA_DEF_BLOCK 512   /* records */

struct ra_def_block {
  struct ra_def_block *prev, *next;
  size_t   count;
  uint64_t words[];
};

/* A request to write: the rows it has on the ring, counted from the tail once every request before
 * it is written. */
struct ra_keep {
  struct ra_keep *next;
  char    *path, *part;   /* the segment's name, and the name it is written under */
  size_t   words, rows;
  int64_t  dropped, at;
  int      pinned_count[RA_PIN_KINDS];
  int64_t  pinned[RA_PIN_KINDS][RA_PINNED][2];
};

/* ------------------------------------------------------------ definitions */

/* Called with the lock held. The record is whole before the count that admits it moves. */
static int defs_add(ra_defs *defs, const uint64_t *record, int64_t id) {
  struct ra_def_block *block = defs->last;
  if (!block || block->count == RA_DEF_BLOCK) {
    block = ra_calloc(1, sizeof(*block) + RA_DEF_BLOCK * defs->width * sizeof(uint64_t));
    if (!block) return 0;
    block->prev = defs->last;
    if (defs->last) defs->last->next = block; else defs->first = block;
    defs->last = block;
  }
  memcpy(block->words + block->count * defs->width, record, defs->width * sizeof(uint64_t));
  block->count++;
  if (id > defs->top) defs->top = id;
  return 1;
}

/* A dictionary entry or a path, on a stream that holds, is kept here and the caller is done with
 * it. The lock is waited for: a definition lost would leave every later row that names it unread,
 * for as long as the stream lives, and the writer holds the lock for a few instructions at a time. */
int ra_hold_defines(sink *s, slot *sl) {
  if (sl->kind != SLOT_DICT && sl->kind != SLOT_PATH) return 0;

  uint64_t record[PATH_FIELDS];
  int added;
  pthread_mutex_lock(&s->mu);
  if (sl->kind == SLOT_DICT) {
    record[0] = (uint64_t)sl->dict_id;
    record[1] = (uint64_t)(uintptr_t)sl->dict_str.ptr;
    record[2] = (uint64_t)sl->dict_str.len;
    added = sl->dict_id >= 0 && defs_add(&s->strings, record, sl->dict_id);
  } else {
    for (int i = 0; i < PATH_FIELDS; i++) record[i] = (uint64_t)sl->rec[i];
    added = defs_add(&s->paths, record, sl->rec[0]);
  }
  if (!added) __atomic_fetch_add(&s->dropped, 1, __ATOMIC_RELAXED);
  pthread_mutex_unlock(&s->mu);

  if (!added) free(sl->dict_str.ptr);
  return 1;
}

static void defs_free(ra_defs *defs, int strings) {
  struct ra_def_block *block = defs->first;
  while (block) {
    struct ra_def_block *next = block->next;
    if (strings) {
      for (size_t i = 0; i < block->count; i++) free((char *)(uintptr_t)block->words[i * 3 + 1]);
    }
    free(block);
    block = next;
  }
  defs->first = defs->last = NULL;
}

static void free_keep(struct ra_keep *keep) {
  free(keep->path);
  free(keep->part);
  free(keep);
}

void ra_hold_free(sink *s) {
  defs_free(&s->strings, 1);
  defs_free(&s->paths, 0);
  while (s->keeps) {
    struct ra_keep *keep = s->keeps;
    s->keeps = keep->next;
    free_keep(keep);
  }
}

/* ------------------------------------------------------------ the recorder's side */

/* Which kind of pinned row a row's first word says it is: 0 an entry row, 1 an inner entry row, -1
 * a row that is not pinned. */
static int pin_kind(uint64_t head) {
  switch (head & 0xff) {
    case SLOT_ENTRY: return 0;
    case SLOT_INNER_ENTRY: return 1;
    default: return -1;
  }
}

static const int PIN_OPS[RA_PIN_KINDS] = { OP_ENTRY, OP_INNER_ENTRY };

/* Gives up the oldest row. Called with the lock held, and only while no kept request waits. A
 * word there that is not the start of a row should be impossible, and is answered as every broken
 * invariant is: the stream is disabled and Ruby opens another. Nothing is reported from here, since
 * this is the recording thread and the report may not be waited for. */
static int drop_oldest(sink *s) {
  uint64_t row[3];
  size_t n = (size_t)(s->words[s->tail] >> RA_ROW_SHIFT);
  if (n < 3 || n > RA_ROW_MAX || n > s->held_words) {
#ifdef RA_ABORT_ON_INVARIANT
    abort();
#endif
    /* coverage:off -- invariant guard only a bug in the extension reaches */
    s->disabled = 1;
    return 0;
  }
  /* coverage:on */
  int pinned = pin_kind(s->words[s->tail]);
  if (pinned >= 0) {
    ra_ring_read(s, s->tail, row, 3);
    int64_t *pin = s->pinned[pinned][s->pinned_count[pinned]++ % RA_PINNED];
    pin[0] = (int64_t)row[1];
    pin[1] = (int64_t)row[2];
  }
  s->tail = (s->tail + n) % s->cap;
  s->used -= n;
  s->rows--;
  s->held_words -= n;
  s->held_rows--;
  s->held_dropped++;
  return 1;
}

/* Makes room for a row of `n` words by giving up the oldest rows of the request being held. Returns
 * 0 when it may not or cannot, and the row is then the one dropped. Called with the lock held. */
int ra_hold_room(sink *s, size_t n) {
  if (!s->hold || s->keeps || n > s->cap) return 0;
  while (s->cap - s->used < n && s->held_rows > 0) {
    if (!drop_oldest(s)) return 0;
  }
  return s->cap - s->used >= n;
}

static void forget_held(sink *s) {
  s->held_words = s->held_rows = 0;
  s->request_words = 0;
  s->held_dropped = 0;
  memset(s->pinned_count, 0, sizeof(s->pinned_count));
}

/* discard: the rows held since the last keep or discard were never here. Waits for the lock, as
 * keep does: a request ends once, and its rows must not run on into the next one's. */
static VALUE sink_discard(VALUE self) {
  sink *s = ra_sink_of(self);
  if (!s->hold) return Qnil;

  pthread_mutex_lock(&s->mu);
  s->head = (s->head + s->cap - s->held_words) % s->cap;
  s->used -= s->held_words;
  s->rows -= s->held_rows;
  forget_held(s);
  if (s->used == 0) s->head = s->tail = 0;
  pthread_mutex_unlock(&s->mu);
  return Qnil;
}

#define RA_PART ".part"

static struct ra_keep *new_keep(VALUE path) {
  struct ra_keep *keep = ra_calloc(1, sizeof(*keep));
  size_t len = (size_t)RSTRING_LEN(path);
  if (!keep) return NULL;

  keep->path = ra_malloc(len + 1);
  keep->part = ra_malloc(len + sizeof(RA_PART));
  if (!keep->path || !keep->part) {
    free_keep(keep);
    return NULL;
  }
  memcpy(keep->path, RSTRING_PTR(path), len);
  keep->path[len] = '\0';
  memcpy(keep->part, keep->path, len);
  memcpy(keep->part + len, RA_PART, sizeof(RA_PART));
  return keep;
}

/* Called with the lock held. */
static void queue_keep(sink *s, struct ra_keep *keep) {
  keep->words = s->held_words;
  keep->rows = s->held_rows;
  keep->dropped = s->held_dropped;
  keep->at = (int64_t)time(NULL);
  for (int kind = 0; kind < RA_PIN_KINDS; kind++) {
    keep->pinned_count[kind] = s->pinned_count[kind] < RA_PINNED ? (int)s->pinned_count[kind] : RA_PINNED;
  }
  memcpy(keep->pinned, s->pinned, sizeof(keep->pinned));

  if (s->keeps_last) s->keeps_last->next = keep; else s->keeps = keep;
  s->keeps_last = keep;
  __atomic_fetch_add(&s->dropped, keep->dropped, __ATOMIC_RELAXED);
  forget_held(s);
  pthread_cond_signal(&s->not_empty);
}

/* keep(path): the rows held since the last keep or discard are written to `path` as a segment of
 * their own. False when nothing was held, and no file is made. */
static VALUE sink_keep(VALUE self, VALUE path) {
  sink *s = ra_sink_of(self);
  StringValue(path);
  if (!s->hold) return Qfalse;

  struct ra_keep *keep = new_keep(path);
  if (!keep) {   /* no memory to say what to write: the request goes the way a healthy one does */
    sink_discard(self);
    return Qfalse;
  }

  pthread_mutex_lock(&s->mu);
  int kept = !s->disabled && s->held_rows > 0;
  if (kept) queue_keep(s, keep);
  pthread_mutex_unlock(&s->mu);

  if (kept) return Qtrue;
  free_keep(keep);
  return Qfalse;
}

/* largest_request: the bytes the largest request this stream has held took, or would have taken
 * in a ring with room for it. Only the stream's own thread adds to it, with the GVL held. */
static VALUE sink_largest_request(VALUE self) {
  return LL2NUM(ra_sink_of(self)->largest_words * (int64_t)sizeof(uint64_t));
}

/* held(most): the newest whole rows of the request being held, at most `most` words of them, as
 * [words, rows left out]. The words are the rows as the ring has them, in a String of 64-bit
 * integers, for Trace::NilOrigin to read while the request is still open. nil for a stream that
 * does not hold.
 *
 * Only the thread that owns the stream adds to what is held, and it is the one asking, so the size
 * is read before the lock is taken and the String is made with no lock held. */
static VALUE sink_held(VALUE self, VALUE most) {
  sink *s = ra_sink_of(self);
  size_t limit = NUM2SIZET(most);
  if (!s->hold) return Qnil;

  size_t room = s->held_words < limit ? s->held_words : limit;
  VALUE words = rb_str_buf_new((long)(room * sizeof(uint64_t)));
  size_t left = 0, skipped = 0;

  pthread_mutex_lock(&s->mu);
  size_t at = (s->head + s->cap - s->held_words) % s->cap;
  left = s->held_words;
  while (left > room) {
    size_t n = (size_t)(s->words[at] >> RA_ROW_SHIFT);
    if (n < 1 || n > left) { left = 0; break; }   /* not the start of a row: hand over nothing */
    at = (at + n) % s->cap;
    left -= n;
    skipped++;
  }
  ra_ring_read(s, at, (uint64_t *)RSTRING_PTR(words), left);
  pthread_mutex_unlock(&s->mu);

  rb_str_set_len(words, (long)(left * sizeof(uint64_t)));
  return rb_assoc_new(words, SIZET2NUM(skipped));
}

/* ------------------------------------------------------------ the writer's side */

/* The definitions that were there when the writer looked. */
struct defs_seen { struct ra_def_block *first, *last; size_t last_count; };

static struct defs_seen defs_look(const ra_defs *defs) {
  struct defs_seen seen = { defs->first, defs->last, defs->last ? defs->last->count : 0 };
  return seen;
}

static size_t seen_in(const struct defs_seen *seen, const struct ra_def_block *block) {
  return block == seen->last ? seen->last_count : RA_DEF_BLOCK;
}

/* The ids a kept request names, a bit for each. Without the memory for them every definition is
 * written, which reads the same and is only larger. */
struct named { uint8_t *bits; int64_t top; };

#define RA_NAMED_MOST (1LL << 32)   /* ids past this many are not worth a table: write them all */

static struct named named_upto(int64_t top) {
  struct named ids = { NULL, top };
  if (top >= 0 && top < RA_NAMED_MOST) ids.bits = ra_calloc((size_t)(top / 8) + 1, 1);
  return ids;
}

static void name(struct named *ids, int64_t id) {
  if (ids->bits && id >= 0 && id <= ids->top) ids->bits[id >> 3] |= (uint8_t)(1 << (id & 7));
}

static int named(const struct named *ids, int64_t id) {
  if (!ids->bits) return 1;
  return id >= 0 && id <= ids->top && (ids->bits[id >> 3] >> (id & 7)) & 1;
}

struct kept {
  struct named strings, paths;
  int pinned_live;   /* a bit for each pinned row whose tree still has a row, RA_PINNED to a kind */
};

/* A row's values follow its fixed fields: the tier, the true count, the count stored, the
 * receiver's id, then each stored value's class, their object ids and, in a keywords row, their
 * names. Notes the classes and the names. Returns 0 for a tail that does not fit its row. */
static int name_values(struct kept *k, const uint64_t *row, size_t n, size_t fixed, int keywords) {
  if (!(row[0] & RA_ROW_TAIL)) return 1;
  if (n < 1 + fixed + 4) return 0;

  const uint64_t *tail = row + 1 + fixed;
  int64_t stored = (int64_t)tail[2];
  if (stored < 0 || stored > MAX_ARGS || 1 + fixed + 4 + (size_t)stored * (keywords ? 3 : 1) > n) return 0;
  for (int64_t i = 0; i < stored; i++) name(&k->strings, (int64_t)tail[4 + i]);
  for (int64_t i = 0; keywords && i < stored; i++) name(&k->strings, (int64_t)tail[4 + 2 * stored + i]);
  return 1;
}

/* How many fixed fields each kind of row a stream holds has, 0 for a kind it never holds. */
static const size_t HELD_FIELDS[] = { 0, CALL_FIELDS, 0, 4, 2, 7, 2, 0, 3, 2, 6, 2 };

/* Notes every string and path one row names. Returns 0 for a row that makes no sense. */
static int name_row(struct kept *k, const uint64_t *row, size_t n) {
  int kind = (int)(row[0] & 0xff);
  if (kind > SLOT_LAST || HELD_FIELDS[kind] == 0 || n < 1 + HELD_FIELDS[kind]) return 0;

  switch (kind) {
    case SLOT_CALL:
      name(&k->paths, (int64_t)row[3]);
      name(&k->strings, (int64_t)row[4]);
      break;
    case SLOT_RETURN:
      name(&k->strings, (int64_t)row[3]);
      break;
    case SLOT_UNWIND:
      name(&k->strings, (int64_t)row[3]);
      name(&k->strings, (int64_t)row[4]);
      name(&k->strings, (int64_t)row[6]);
      name(&k->strings, (int64_t)row[7]);
      break;
    case SLOT_ENTRY:
    case SLOT_INNER_ENTRY:
      name(&k->strings, (int64_t)row[2]);
      break;
    case SLOT_ANSWERED:
      name(&k->strings, (int64_t)row[3]);
      break;
    case SLOT_VALUE:
      if (row[3] == VALUE_KEYWORD) name(&k->strings, (int64_t)row[4]);
      break;
  }
  return name_values(k, row, n, HELD_FIELDS[kind], kind == SLOT_KWARGS || kind == SLOT_IVARS);
}

static void note_tree(struct kept *k, const struct ra_keep *keep, const uint64_t *row) {
  if (pin_kind(row[0]) >= 0) return;
  for (int kind = 0; kind < RA_PIN_KINDS; kind++) {
    for (int i = 0; i < keep->pinned_count[kind]; i++) {
      if (keep->pinned[kind][i][0] == (int64_t)row[1]) k->pinned_live |= 1 << (kind * RA_PINNED + i);
    }
  }
}

/* Reads the request's rows where they lie, from word `at`. The recorder writes only past the head
 * and gives up no row while a kept request waits, so these are the writer's until it gives them
 * back. */
static int name_rows(sink *s, const struct ra_keep *keep, size_t at, struct kept *k) {
  uint64_t row[RA_ROW_MAX];
  size_t taken = 0;
  for (size_t i = 0; i < keep->rows; i++) {
    size_t start = (at + taken) % s->cap;
    size_t n = (size_t)(s->words[start] >> RA_ROW_SHIFT);
    RA_GUARD(s, n >= 1 && n <= RA_ROW_MAX && taken + n <= keep->words, 0);
    ra_ring_read(s, start, row, n);
    RA_GUARD(s, name_row(k, row, n), 0);
    note_tree(k, keep, row);
    taken += n;
  }
  return 1;
}

/* A path that is named names its caller's path and four strings. A caller is defined before the
 * paths that go through it, so going from the newest back reaches every ancestor. */
static void name_ancestors(const struct defs_seen *paths, struct kept *k) {
  for (struct ra_def_block *block = paths->last; block; block = block->prev) {
    for (size_t i = seen_in(paths, block); i-- > 0;) {
      const uint64_t *path = block->words + i * PATH_FIELDS;
      if (!named(&k->paths, (int64_t)path[0])) continue;
      name(&k->paths, (int64_t)path[1]);
      name(&k->strings, (int64_t)path[2]);
      name(&k->strings, (int64_t)path[4]);
      name(&k->strings, (int64_t)path[5]);
      name(&k->strings, (int64_t)path[7]);
    }
  }
}

static void write_strings(FILE *file, const struct defs_seen *strings, const struct kept *k) {
  for (struct ra_def_block *block = strings->first; block; block = block->next) {
    for (size_t i = 0; i < seen_in(strings, block); i++) {
      const uint64_t *entry = block->words + i * 3;
      if (!named(&k->strings, (int64_t)entry[0])) continue;
      ra_write_dict(file, (int64_t)entry[0], (const char *)(uintptr_t)entry[1], (long)entry[2]);
    }
    if (block == strings->last) break;
  }
}

static void write_paths(FILE *file, const struct defs_seen *paths, const struct kept *k) {
  for (struct ra_def_block *block = paths->first; block; block = block->next) {
    for (size_t i = 0; i < seen_in(paths, block); i++) {
      const int64_t *path = (const int64_t *)(block->words + i * PATH_FIELDS);
      if (named(&k->paths, path[0])) ra_write_path(file, path);
    }
    if (block == paths->last) break;
  }
}

/* The segment says first that it is one request that was kept, how many of its rows the ring had
 * no room for, and when it was kept, in seconds since 1970. */
static void write_head(FILE *file, const struct ra_keep *keep) {
  ra_mark_format(file);
  fprintf(file, "[%d,%lld,%lld]\n", OP_HELD, (long long)keep->dropped, (long long)keep->at);
}

static void write_pinned(FILE *file, const struct ra_keep *keep, const struct kept *k) {
  for (int kind = 0; kind < RA_PIN_KINDS; kind++) {
    for (int i = 0; i < keep->pinned_count[kind]; i++) {
      if (!(k->pinned_live & (1 << (kind * RA_PINNED + i)))) continue;
      const int64_t *pin = keep->pinned[kind][i];
      fprintf(file, "[%d,%lld,%lld]\n", PIN_OPS[kind], (long long)pin[0], (long long)pin[1]);
    }
  }
}

struct looked { size_t at; struct defs_seen strings, paths; int64_t strings_top, paths_top; };

static int write_kept(sink *s, const struct ra_keep *keep, const struct looked *seen, char *out) {
  struct kept k = { named_upto(seen->strings_top), named_upto(seen->paths_top), 0 };
  int whole = name_rows(s, keep, seen->at, &k);
  if (whole) {
    for (int kind = 0; kind < RA_PIN_KINDS; kind++) {
      for (int i = 0; i < keep->pinned_count[kind]; i++) {
        if (k.pinned_live & (1 << (kind * RA_PINNED + i))) name(&k.strings, keep->pinned[kind][i][1]);
      }
    }
    name_ancestors(&seen->paths, &k);

    write_head(s->file, keep);
    write_strings(s->file, &seen->strings, &k);
    write_paths(s->file, &seen->paths, &k);
    write_pinned(s->file, keep, &k);
    ra_note_io_error(s);
    whole = ra_drain_rows(s, seen->at, keep->rows, out) == keep->words;
  }
  free(k.strings.bits);
  free(k.paths.bits);
  return whole;
}

static void report_segment(sink *s, const char *what, const char *path) {
  char msg[256];
  __atomic_fetch_add(&ra_write_errors, 1, __ATOMIC_RELAXED);
  snprintf(msg, sizeof(msg), "runtime_analysis native: could not %s segment %s: %s\n", what, path, strerror(errno));
  ra_report_once(s, msg);
}

/* A segment that could not be written whole, because a row made no sense, is not left behind. */
static void write_segment(sink *s, const struct ra_keep *keep, const struct looked *seen, char *out) {
  s->file = fopen(keep->part, "w");
  if (!s->file) {
    report_segment(s, "open", keep->part);
    return;
  }
  s->write_failed = 0;
  int whole = write_kept(s, keep, seen, out);
  fclose(s->file);
  s->file = NULL;
  if (!whole) unlink(keep->part);
  else if (rename(keep->part, keep->path) != 0) report_segment(s, "name", keep->path);
}

/* The writer of a stream that holds: asleep until a request is kept, and at the stream's close it
 * writes the ones still waiting and leaves what was only held. A request stays first in the list
 * while it is written, which is what tells the recorder its rows are not to be given up. */
void ra_hold_main(sink *s, char *out) {
  for (;;) {
    pthread_mutex_lock(&s->mu);
    while (!s->keeps && s->running && !s->disabled) pthread_cond_wait(&s->not_empty, &s->mu);
    struct ra_keep *keep = s->keeps;
    if (s->disabled || !keep) {
      pthread_mutex_unlock(&s->mu);
      return;
    }
    struct looked seen = { s->tail, defs_look(&s->strings), defs_look(&s->paths), s->strings.top, s->paths.top };
    long stall = ra_testing_stall_asked(s);
    pthread_mutex_unlock(&s->mu);

    ra_testing_stall(s, stall);
    write_segment(s, keep, &seen, out);

    pthread_mutex_lock(&s->mu);
    s->tail = (seen.at + keep->words) % s->cap;
    s->used -= keep->words;
    s->rows -= keep->rows;
    s->keeps = keep->next;
    if (!s->keeps) s->keeps_last = NULL;
    if (s->used == 0) s->head = s->tail = 0;
    pthread_mutex_unlock(&s->mu);

    free_keep(keep);
  }
}

void Init_ra_hold(VALUE cSink) {
  rb_define_method(cSink, "keep", sink_keep, 1);
  rb_define_method(cSink, "discard", sink_discard, 0);
  rb_define_method(cSink, "held", sink_held, 1);
  rb_define_method(cSink, "largest_request", sink_largest_request, 0);

  /* What a held row's first word says, for the reader of #held: its kind in the low byte, whether
   * values follow its fixed fields, and its length in words above RA_ROW_SHIFT bits. */
  rb_define_const(cSink, "ROW_CALL", INT2FIX(SLOT_CALL));
  rb_define_const(cSink, "ROW_RETURN", INT2FIX(SLOT_RETURN));
  rb_define_const(cSink, "ROW_KWARGS", INT2FIX(SLOT_KWARGS));
  rb_define_const(cSink, "ROW_UNWIND", INT2FIX(SLOT_UNWIND));
  rb_define_const(cSink, "ROW_ENTRY", INT2FIX(SLOT_ENTRY));
  rb_define_const(cSink, "ROW_TAIL", INT2FIX(RA_ROW_TAIL));
  rb_define_const(cSink, "ROW_SHIFT", INT2FIX(RA_ROW_SHIFT));
}
