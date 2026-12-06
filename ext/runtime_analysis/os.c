#include "os.h"

#ifdef RA_TESTING
#include <errno.h>

/* For each kind of request, how many more are to be answered before one is refused: 1 refuses the
 * next. 0 refuses none, which is how it starts and how it is left once one has been refused. */
enum { RA_OS_MALLOC, RA_OS_CALLOC, RA_OS_REALLOC, RA_OS_THREAD, RA_OS_KINDS };
static long ra_refuse_in[RA_OS_KINDS];

/* How many requests after that one are refused too, one after the other. */
static long ra_refuse_more[RA_OS_KINDS];

static int refused(int kind) {
  if (__atomic_load_n(&ra_refuse_in[kind], __ATOMIC_RELAXED) == 0) return 0;
  if (__atomic_sub_fetch(&ra_refuse_in[kind], 1, __ATOMIC_RELAXED) != 0) return 0;
  if (__atomic_load_n(&ra_refuse_more[kind], __ATOMIC_RELAXED) > 0) {
    __atomic_sub_fetch(&ra_refuse_more[kind], 1, __ATOMIC_RELAXED);
    __atomic_store_n(&ra_refuse_in[kind], 1, __ATOMIC_RELAXED);
  }
  return 1;
}

void *ra_malloc(size_t size) {
  return refused(RA_OS_MALLOC) ? NULL : malloc(size);
}

void *ra_calloc(size_t count, size_t size) {
  return refused(RA_OS_CALLOC) ? NULL : calloc(count, size);
}

void *ra_realloc(void *was, size_t size) {
  return refused(RA_OS_REALLOC) ? NULL : realloc(was, size);
}

int ra_thread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*run)(void *), void *arg) {
  return refused(RA_OS_THREAD) ? EAGAIN : pthread_create(thread, attr, run, arg);
}

static int kind_of(VALUE what) {
  static const char *const names[RA_OS_KINDS] = { "malloc", "calloc", "realloc", "thread" };
  const char *name = rb_id2name(rb_to_id(what));
  for (int kind = 0; kind < RA_OS_KINDS; kind++) {
    if (strcmp(name, names[kind]) == 0) return kind;
  }
  rb_raise(rb_eArgError, "runtime_analysis native: the system is not asked for %s", name);
}

/* refuse(what, nth, times = 1): the nth request from now for :malloc, :calloc, :realloc or a
 * :thread is refused, as the system refuses one it has no room for, and with it as many of those
 * that follow as make `times`. An nth of 0 refuses none. */
static VALUE testing_refuse(int argc, VALUE *argv, VALUE self) {
  VALUE what, nth, times;
  rb_scan_args(argc, argv, "21", &what, &nth, &times);
  int kind = kind_of(what);
  __atomic_store_n(&ra_refuse_more[kind], NIL_P(times) ? 0 : NUM2LONG(times) - 1, __ATOMIC_RELAXED);
  __atomic_store_n(&ra_refuse_in[kind], NUM2LONG(nth), __ATOMIC_RELAXED);
  return Qnil;
}

/* refusing?(what): whether a request of that kind is still to be refused. */
static VALUE testing_refusing_p(VALUE self, VALUE what) {
  return __atomic_load_n(&ra_refuse_in[kind_of(what)], __ATOMIC_RELAXED) ? Qtrue : Qfalse;
}

void Init_ra_os(VALUE mTesting) {
  rb_define_singleton_method(mTesting, "refuse", testing_refuse, -1);
  rb_define_singleton_method(mTesting, "refusing?", testing_refusing_p, 1);
}
#else
/* The build that is shipped has nothing here: os.h names the system's own calls. */
typedef int ra_os_has_no_shim;
#endif
