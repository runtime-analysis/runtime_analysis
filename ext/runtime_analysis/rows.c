#include "sink.h"
#include <errno.h>
#include <poll.h>
#include <sched.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* A row as text. The writer thread turns each row it takes from the ring into one line of the
 * recording: a JSON array of integers, led by the row's opcode. Calls, returns and keywords are
 * formatted into the batch's buffer, and the rarer rows are written one at a time. Nothing here
 * touches a Ruby object. */

static void write_json_string(FILE *f, const char *s, long len) {
  fputc('"', f);
  for (long i = 0; i < len; i++) {
    unsigned char c = (unsigned char)s[i];
    switch (c) {
      case '"':  fputs("\\\"", f); break;
      case '\\': fputs("\\\\", f); break;
      case '\b': fputs("\\b", f);  break;
      case '\f': fputs("\\f", f);  break;
      case '\n': fputs("\\n", f);  break;
      case '\r': fputs("\\r", f);  break;
      case '\t': fputs("\\t", f);  break;
      default:
        if (c < 0x20) {
          fprintf(f, "\\u%04x", c);
        } else {
          fputc(c, f);
        }
    }
  }
  fputc('"', f);
}

/* A negative length marks an interned nil (e.g. an anonymous class name): the offline logger writes
 * JSON null for it, so we match that byte-for-byte rather than crash. */
void ra_write_dict(FILE *file, int64_t id, const char *string, long len) {
  fprintf(file, "[0,%lld,", (long long)id);
  if (len < 0) {
    fputs("null", file);
  } else {
    write_json_string(file, string, len);
  }
  fputs("]\n", file);
}

static void consume_dict(sink *s, slot *sl) {
  RA_GUARD(s, sl->dict_id >= 0, );

  ra_write_dict(s->file, sl->dict_id, sl->dict_str.ptr, sl->dict_str.len);
  free(sl->dict_str.ptr);
  sl->dict_str.ptr = NULL;
}

static void write_bool(FILE *f, int64_t v) { fputs(v ? "true" : "false", f); }

void ra_write_path(FILE *file, const int64_t *fields) {
  fprintf(file, "[%d", OP_PATH);
  for (int i = 0; i < PATH_FIELDS; i++) {
    fputc(',', file);
    if (i == F_PATH_CLASS_METHOD) {
      write_bool(file, fields[i]);
    } else {
      fprintf(file, "%lld", (long long)fields[i]);
    }
  }
  fputs("]\n", file);
}

/* The digits of an integer, written at `at`. Returns where the next character goes. */
static char *put_int(char *at, int64_t value) {
  char digits[20];
  int count = 0;
  uint64_t rest = value < 0 ? (uint64_t)0 - (uint64_t)value : (uint64_t)value;
  if (value < 0) *at++ = '-';
  do { digits[count++] = (char)('0' + rest % 10); rest /= 10; } while (rest);
  while (count) *at++ = digits[--count];
  return at;
}

static char *put_field(char *at, int64_t value) {
  *at++ = ',';
  return put_int(at, value);
}

/* Calls, returns and keywords are nearly all of what a recording holds, so their rows are formatted
 * straight from the packed words, with no slot in between. The widest is a keywords row with MAX_ARGS
 * keywords at tier 3: 53 integers of at most 21 characters each, so RA_ROW_TEXT_MAX bytes hold any of
 * them. Each returns where the text ends, or NULL for a row whose tail makes no sense.
 *
 * A row's tail is its tier, the true count, the count stored, the receiver's id, and then the stored
 * values' classes, their object ids and, in a keywords row, their names. */
static char *open_row(char *at, int op, const uint64_t *fields, int count) {
  *at++ = '[';
  at = put_int(at, op);
  for (int i = 0; i < count; i++) at = put_field(at, (int64_t)fields[i]);
  return at;
}

static char *close_row(char *at) {
  *at++ = ']';
  *at++ = '\n';
  return at;
}

static int stored(const uint64_t *tail) {
  int64_t argn = (int64_t)tail[2];
  return (argn < 0 || argn > MAX_ARGS) ? -1 : (int)argn;
}

/* [OP_CALL, tree, step, path, file, line], then at tier 2 the tier, the count and each class, and at
 * tier 3 the tier, the count, the receiver's id and each class with its object id. */
static char *format_call(const uint64_t *row, char *at) {
  at = open_row(at, OP_CALL, row + 1, CALL_FIELDS);
  if (row[0] & RA_ROW_TAIL) {
    const uint64_t *tail = row + 1 + CALL_FIELDS;
    int64_t tier = (int64_t)tail[0];
    int argn = stored(tail);
    if ((tier != 2 && tier != 3) || argn < 0) return NULL;
    at = put_field(put_field(at, tier), (int64_t)tail[1]);
    if (tier == 3) at = put_field(at, (int64_t)tail[3]);
    for (int i = 0; i < argn; i++) {
      at = put_field(at, (int64_t)tail[4 + i]);
      if (tier == 3) at = put_field(at, (int64_t)tail[4 + argn + i]);
    }
  }
  return close_row(at);
}

/* [OP_RETURN, tree, step, class, object id]. An Array, which a tier of 1 marks, adds its true size
 * and the class and id of each element stored. */
static char *format_return(const uint64_t *row, char *at) {
  const uint64_t *tail = row + 1 + 4;
  int argn = (row[0] & RA_ROW_TAIL) ? stored(tail) : -1;
  if (argn < 0) return NULL;

  at = open_row(at, OP_RETURN, row + 1, 4);
  if (tail[0] == 1) {
    at = put_field(at, (int64_t)tail[1]);
    for (int i = 0; i < argn; i++) at = put_field(put_field(at, (int64_t)tail[4 + i]), (int64_t)tail[4 + argn + i]);
  }
  return close_row(at);
}

/* [OP_KWARGS, tree, step, tier, count], then each keyword's name and class and, at tier 3, its
 * value's object id. An IVARS row is the same with its own opcode: each ivar a call wrote. */
static char *format_named(int op, const uint64_t *row, char *at) {
  const uint64_t *tail = row + 1 + 2;
  int argn = (row[0] & RA_ROW_TAIL) ? stored(tail) : -1;
  if (argn < 0) return NULL;

  at = open_row(at, op, row + 1, 2);
  at = put_field(put_field(at, (int64_t)tail[0]), (int64_t)tail[1]);
  for (int i = 0; i < argn; i++) {
    at = put_field(put_field(at, (int64_t)tail[4 + 2 * argn + i]), (int64_t)tail[4 + i]);
    if (tail[0] == 3) at = put_field(at, (int64_t)tail[4 + argn + i]);
  }
  return close_row(at);
}

/* [OP_VALUE, tree, step, role, key, how, print]: one value a probed call carried or returned. */
static char *format_value(const uint64_t *row, char *at) {
  return close_row(open_row(at, OP_VALUE, row + 1, 6));
}

int ra_formatted(int kind) {
  return kind == SLOT_CALL || kind == SLOT_RETURN || kind == SLOT_KWARGS || kind == SLOT_VALUE || kind == SLOT_IVARS;
}

char *ra_format_row(const uint64_t *row, char *at) {
  switch (row[0] & 0xff) {
    case SLOT_CALL: return format_call(row, at);
    case SLOT_RETURN: return format_return(row, at);
    case SLOT_VALUE: return format_value(row, at);
    case SLOT_IVARS: return format_named(OP_IVARS, row, at);
    default: return format_named(OP_KWARGS, row, at);
  }
}

/* Tier-4 unwind row: [OP_UNWIND, tree, step, exception_class_id, raise_file_id, raise_line,
 * missing_name_id, receiver_class_id], from rec[0..6]. The last four are -1 where the run had nothing
 * to say: no backtrace, or an exception that is not a missing name. */
static void consume_unwind(sink *s, slot *sl) {
  int64_t *r = sl->rec;
  fprintf(s->file, "[%d,%lld,%lld,%lld,%lld,%lld,%lld,%lld]\n", OP_UNWIND, (long long)r[0], (long long)r[1],
          (long long)r[2], (long long)r[3], (long long)r[4], (long long)r[5], (long long)r[6]);
}

/* Entry-point row: [OP_ENTRY, tree, entry_point_id], one per tree, from rec[0..1]. */
static void consume_entry(sink *s, slot *sl) {
  int64_t *r = sl->rec;
  fprintf(s->file, "[%d,%lld,%lld]\n", OP_ENTRY, (long long)r[0], (long long)r[1]);
}

/* A request or job that ran inside a tree with an entry point of its own: [OP_INNER_ENTRY, tree,
 * identity_id], from rec[0..1]. A tree has one for each such request or job. */
static void consume_inner_entry(sink *s, slot *sl) {
  int64_t *r = sl->rec;
  fprintf(s->file, "[%d,%lld,%lld]\n", OP_INNER_ENTRY, (long long)r[0], (long long)r[1]);
}

/* The name a method_missing was asked for: [OP_ANSWERED, tree, step, name_id], from rec[0..2]. */
static void consume_answered(sink *s, slot *sl) {
  int64_t *r = sl->rec;
  fprintf(s->file, "[%d,%lld,%lld,%lld]\n", OP_ANSWERED, (long long)r[0], (long long)r[1], (long long)r[2]);
}

/* Roll the segment: open the next file first so a failure leaves the current one intact rather than
 * stranding the stream with no file. */
/* Every segment is read by itself, so each says what format it is in, on its first line. Returns
 * the bytes written. */
int64_t ra_mark_format(FILE *file) {
  int written = fprintf(file, "[%d,%d]\n", OP_FORMAT, RA_FORMAT_VERSION);
  return written > 0 ? written : 0;
}

static void consume_roll(sink *s, slot *sl) {
  char *newpath = sl->dict_str.ptr;
  if (newpath) {
    FILE *nf = fopen(newpath, "a");
    if (nf) {
      if (s->file) { fflush(s->file); fclose(s->file); }
      s->file = nf;
      s->write_failed = 0;
      s->bytes_written = ra_mark_format(nf);
    } else {
      char msg[256];
      __atomic_fetch_add(&ra_write_errors, 1, __ATOMIC_RELAXED);
      snprintf(msg, sizeof(msg), "runtime_analysis native: could not open segment %s: %s\n",
               newpath, strerror(errno));
      ra_report_once(s, msg);
    }
    free(newpath);
  }
}

/* A write can fail: a full disk, an I/O error. Raising that into the recorded program would hurt
 * it, so the first failure on a stream is reported on stderr and the rest pass. Called straight
 * after the write or the flush, while errno is still the one it left. */
void ra_note_io_error(sink *s) {
  if (ferror(s->file)) {
    if (!s->write_failed) {
      s->write_failed = 1;
      __atomic_fetch_add(&ra_write_errors, 1, __ATOMIC_RELAXED);
    }
    char msg[256];
    snprintf(msg, sizeof(msg), "runtime_analysis native: write error on output segment: %s\n",
             strerror(errno));
    ra_report_once(s, msg);
  }
}

void ra_consume_slot(sink *s, slot *sl) {
  switch (sl->kind) {
    case SLOT_DICT:
      RA_GUARD(s, s->file, );
      consume_dict(s, sl);
      ra_note_io_error(s);
      s->bytes_written = ftello(s->file);
      break;
    case SLOT_PATH:
      RA_GUARD(s, s->file, );
      ra_write_path(s->file, sl->rec);
      ra_note_io_error(s);
      s->bytes_written = ftello(s->file);
      break;
    case SLOT_UNWIND:
      RA_GUARD(s, s->file, );
      consume_unwind(s, sl);
      ra_note_io_error(s);
      s->bytes_written = ftello(s->file);
      break;
    case SLOT_ENTRY:
      RA_GUARD(s, s->file, );
      consume_entry(s, sl);
      ra_note_io_error(s);
      s->bytes_written = ftello(s->file);
      break;
    case SLOT_ANSWERED:
      RA_GUARD(s, s->file, );
      consume_answered(s, sl);
      ra_note_io_error(s);
      s->bytes_written = ftello(s->file);
      break;
    case SLOT_INNER_ENTRY:
      RA_GUARD(s, s->file, );
      consume_inner_entry(s, sl);
      ra_note_io_error(s);
      s->bytes_written = ftello(s->file);
      break;
    case SLOT_ROLL:
      consume_roll(s, sl);
      break;
    /* coverage:off -- invariant guard only a bug in the extension reaches */
    default:
      RA_GUARD(s, 0 && "unknown slot kind", );
    /* coverage:on */
  }
}

