#ifndef RA_OS_H
#define RA_OS_H

/* What the extension asks the system for: memory and threads. In the build that is shipped these
 * four are the libc and pthread calls themselves, by name, and nothing stands between.
 *
 * RA_TESTING marks the build the gem's own specs run on, which extconf.rb makes only when it is
 * asked to by name. That build alone has Native::Testing, and everything a spec steers the
 * extension by is compiled under this one flag: a program is never recorded with any of it. There
 * the four go through os.c, where a spec can have the system refuse the next request of a kind:
 * see Native::Testing.refuse. That is how each path taken when the system refuses is run, and what
 * it leaves the program with. */

#include <stdlib.h>
#include <pthread.h>

#ifdef RA_TESTING
#include <ruby.h>

void *ra_malloc(size_t size);
void *ra_calloc(size_t count, size_t size);
void *ra_realloc(void *was, size_t size);
int ra_thread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*run)(void *), void *arg);
void Init_ra_os(VALUE mTesting);
#else
#define ra_malloc malloc
#define ra_calloc calloc
#define ra_realloc realloc
#define ra_thread_create pthread_create
#endif

#endif
