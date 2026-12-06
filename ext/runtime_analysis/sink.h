#ifndef RA_SINK_H
#define RA_SINK_H

#include <ruby.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include "names.h"
#include "os.h"

/*
 * The recording sink of runtime_analysis.
 *
 * Ruby interns every string to a small integer and hands the sink a dictionary entry (an id and its
 * bytes), a path definition, or a row of integers. The sink copies those into memory of its own
 * while the caller still holds the GVL, puts them on a ring, and a writer thread takes them off,
 * turns them into text and writes them.
 *
 * The writer thread never touches a Ruby VALUE. It reads only those copies, so the garbage
 * collector cannot disturb it, compaction included. Every change here has to keep that true.
 *
 * There is one sink for each (pid, tid) recording stream, which Ruby opens and holds as a
 * Native::Sink. Inside the extension a sink is known by its handle, its place in the table of
 * sinks, which is what a fiber keeps of the sink it writes to. A sink has its own ring, writer
 * thread and file, so streams do not affect each other. Starting a new file is a row on the ring
 * like any other, which puts the boundary between the files exactly where the roll was asked for,
 * though the call returns before the file is swapped.
 *
 * The files: sink.c is the streams and what Ruby calls on them, ring.c the ring between a
 * thread and its writer, rows.c a row as text, hold.c a stream that writes only the requests it
 * is told to keep, fast.c the calls the wrapper records by itself, and wrapper.c the wrapper in
 * front of each method.
 */

struct fast_entry;
typedef struct ra_sink sink;
void ra_report_once(sink *s, const char *msg);

/* Tier 2 adds the class of each positional argument. Tier 3 adds the receiver's object id and each
 * argument's, which a reader joins on to find what was sent to a value. A row is built on the stack
 * with no allocation, so it stores at most MAX_ARGS of each and writes the true count beside them.
 * A method with more arguments than that has the rest left out, and a reader can see that it was. */
#define MAX_ARGS 16

/* A path definition, one per route from a tree's root to a call, written once per segment:
 *   [0]=path_id [1]=parent_path_id (0 at a root)
 *   [2]=klass_id [3]=class_method [4]=name_id [5]=file_id [6]=line   (the callee)
 *   [7]=call_file_id [8]=call_line                                   (where the route was first recorded)
 * A call row then names its callee and every ancestor with one path id:
 *   [0]=tree (the call tree's number within this process) [1]=step
 *   [2]=path_id [3]=call_file_id [4]=call_line
 */
#define PATH_FIELDS 9
#define CALL_FIELDS 5
#define REC_FIELDS PATH_FIELDS   /* the widest fixed part any slot holds */
#define F_PATH_CLASS_METHOD 3

/* A check on something that should be impossible: a ring index out of range, a row kind that does
 * not exist. Each guard comes before the access it protects, so a failure means the code was about
 * to step outside its own buffers and has not yet. In a normal build the sink is disabled and the
 * host process carries on, and Ruby opens a fresh sink at the next call tree. Sanitizer builds
 * define RA_ABORT_ON_INVARIANT and abort, so that a bug fails in CI. */
#ifdef RA_ABORT_ON_INVARIANT
#  define RA_GUARD_FAIL(s, retval) abort()
#else
#  define RA_GUARD_FAIL(s, retval) do { (s)->disabled = 1; return retval; } while (0)
#endif

#define RA_GUARD(s, cond, retval)                                                   \
  do {                                                                              \
    if (!(cond)) {                                                                  \
      char _ra_msg[192];                                                            \
      snprintf(_ra_msg, sizeof(_ra_msg),                                            \
               "runtime_analysis native: invariant failed: %s (%s:%d)\n",           \
               #cond, __FILE__, __LINE__);                                          \
      ra_report_once((s), _ra_msg);                                                    \
      RA_GUARD_FAIL(s, retval);                                                     \
    }                                                                               \
  } while (0)

enum slot_kind {
  SLOT_DICT = 0, SLOT_CALL = 1, SLOT_ROLL = 2,
  SLOT_RETURN = 3, SLOT_KWARGS = 4, SLOT_UNWIND = 5, SLOT_ENTRY = 6, SLOT_PATH = 7, SLOT_ANSWERED = 8,
  SLOT_INNER_ENTRY = 9, SLOT_VALUE = 10, SLOT_IVARS = 11
};
#define SLOT_LAST SLOT_IVARS

/* Row opcodes (distinct from the slot kinds above), which are what the readers go by: Index::Rows in
 * the gem and the `ra` binary's. Opcode 1 was the call row before paths, which spelled out callee
 * and container; readers still accept it. */
#define OP_RETURN 2
#define OP_KWARGS 3
#define OP_UNWIND 4
#define OP_ENTRY 5
#define OP_PATH 6
#define OP_CALL 7
#define OP_ANSWERED 8
#define OP_FORMAT 9
#define OP_HELD 10
#define OP_INNER_ENTRY 11
#define OP_VALUE 12
#define VALUE_KEYWORD 2   /* the role of a keyword in a value row, whose key is then a string id */
#define OP_IVARS 13

/* The format the files are written in, which a reader checks before it reads a segment. It goes up
 * only when a change would make an older reader misread a file. Version 1 is the format as it was
 * when the mark was added, so a segment with no mark reads as version 1. */
#define RA_FORMAT_VERSION 1

typedef struct {
  char *ptr;
  long  len;
} dstr;

typedef struct {
  uint8_t kind;
  int64_t dict_id;
  dstr    dict_str;      /* owned; the consumer frees it after writing the entry, or (SLOT_ROLL) opening the path */
  int64_t rec[REC_FIELDS];
  int64_t tier;              /* 0 = no tail, 2 (classes), or 3 (+ object ids); also the KWARGS tier */
  int64_t argc;              /* true positional (or keyword) count; may exceed argn if truncated */
  int     argn;             /* entries actually stored (<= MAX_ARGS) */
  int64_t args[MAX_ARGS];   /* interned class ids (positional args, or keyword-value classes) */
  int64_t recv_oid;          /* tier 3: receiver object id (the join key) */
  int64_t arg_oids[MAX_ARGS];/* tier 3: object ids, paired 1:1 with args[] */
  int64_t kw_names[MAX_ARGS];/* KWARGS: interned keyword name ids, paired 1:1 with args[] */
} slot;

/* A row in the ring: a header word, then only the words the row uses. The header holds the kind in
 * its low byte, whether an argument tail follows in the next bit, and the row's length in words
 * above that. A call with no arguments is 6 words, where a slot is 65. */
#define RA_ROW_MAX 64            /* the widest row is a keywords row with MAX_ARGS: 55 words */
#define RA_ROW_TAIL 0x100
#define RA_ROW_SHIFT 16
#define RA_WORDS_PER_UNIT 64     /* capacity is asked for in units of 512 bytes */

/* A stream that holds (hold.c) keeps its definitions off the ring, since the rows that name them
 * may be written long after or never. Each kind is a list of blocks of records of one width, added
 * to at the end and never moved, so the writer reads the records that were there when it looked
 * while the recorder adds more. */
struct ra_def_block;
typedef struct {
  struct ra_def_block *first, *last;
  size_t  width;   /* words in a record */
  int64_t top;     /* the largest id defined, -1 before any */
} ra_defs;

struct ra_keep;
#define RA_PINNED 8   /* the entry rows remembered after the ring dropped them, of each kind */
#define RA_PIN_KINDS 2   /* entry rows, then inner entry rows */

struct ra_sink {
  uint64_t *words;               /* the ring: rows end to end */
  size_t    cap;                 /* in words */
  size_t    head, tail, used;    /* in words */
  size_t    rows;

  pthread_mutex_t mu;
  pthread_cond_t  not_empty;
  pthread_cond_t  gather;      /* the consumer's short wait for a burst; the producer ends it early */

  pthread_t consumer;
  int       consumer_started;
  int       running;
  int       disabled;         /* an invariant failed: producer drops, consumer stops, host lives on */
  int       diag_reported;    /* a fault was surfaced to stderr once; the rest are suppressed */
  int       write_failed;     /* the file being written has had a failed write counted */
  int64_t   dropped;          /* slots discarded under backpressure or after disable; surfaced to Ruby */

  FILE    *file;
  int64_t  bytes_written;  /* logical size of the current segment; set by the consumer */

  struct fast_entry *fast;       /* the calls this stream's segment has seen: see the fast path, below */
  size_t             fast_cap;   /* in entries */
  size_t             fast_count;
  ra_name           *names;      /* the class and keyword names this segment has defined */
  int      fast_since_slow;      /* rows written the fast way since Ruby last looked at this stream */
  int      gathering;            /* the consumer is in its short wait for a burst */
#ifdef RA_TESTING
  long     test_stall_ms;        /* the consumer sleeps this long before its next batch */
#endif

  /* Holding, see hold.c. The held rows are the newest on the ring: everything pushed since the
   * last keep or discard. */
  int             hold;
  size_t          held_words, held_rows;
  int64_t         request_words;           /* what the held request has been handed, kept on the ring or not */
  int64_t         largest_words;           /* the most any request of this stream was handed */
  int64_t         held_dropped;            /* rows of the held request the ring had no room for */
  /* tree and identity of the entry rows dropped from it, and of the inner entry rows after them */
  int64_t         pinned[RA_PIN_KINDS][RA_PINNED][2];
  size_t          pinned_count[RA_PIN_KINDS];
  struct ra_keep *keeps, *keeps_last;      /* requests to write, oldest first, the first being written */
  ra_defs         strings, paths;
};

/* The sinks, by handle, with NULL for a free one. Every method Ruby calls holds the GVL while it
 * changes this table, so the table needs no lock of its own. Each sink's ring has one. */
extern sink        **ra_sinks;
extern size_t        ra_sinks_cap;
extern unsigned long ra_epoch;   /* moved on by anything that could leave a fiber holding a sink that is gone */
extern int64_t       ra_write_errors;   /* files a writer could not open, write or name; added to atomically */

sink *ra_sink_of(VALUE sink_object);   /* the stream a Native::Sink names; raises once it is closed */

/* ring.c */
void   ra_push_slot(sink *s, slot *sl);
void  *ra_consumer_main(void *arg);
void   ra_gather_init(pthread_cond_t *gather);
void   ra_ring_read(const sink *s, size_t at, uint64_t *row, size_t n);
size_t ra_drain_rows(sink *s, size_t at, size_t batch, char *out);
#ifdef RA_TESTING
long   ra_testing_stall_asked(sink *s);
void   ra_testing_stall(sink *s, long ms);
void   Init_ra_ring_testing(VALUE mTesting);
#else
#  define ra_testing_stall_asked(s) 0L
#  define ra_testing_stall(s, ms) ((void)(ms))
#endif

/* hold.c */
int  ra_hold_defines(sink *s, slot *sl);
int  ra_hold_room(sink *s, size_t n);
void ra_hold_main(sink *s, char *out);
void ra_hold_free(sink *s);
void Init_ra_hold(VALUE cSink);

/* rows.c */
#define RA_ROW_TEXT_MAX 1280   /* the most text one formatted row takes */
int     ra_formatted(int kind);
char   *ra_format_row(const uint64_t *row, char *at);
void    ra_consume_slot(sink *s, slot *sl);
int64_t ra_mark_format(FILE *file);
void    ra_write_dict(FILE *file, int64_t id, const char *string, long len);
void    ra_write_path(FILE *file, const int64_t *fields);
void    ra_note_io_error(sink *s);

void Init_ra_sink(VALUE mNative);

#endif
