#ifndef RA_WRAPPER_H
#define RA_WRAPPER_H

#include <ruby.h>

/* What the Ruby side has told the wrapper, which the code that records a call for it reads too. */
extern int   ra_enabled; /* mirrors Trace.enabled?; toggled by Trace.start/stop */
extern int   ra_tier;    /* mirrors the recorder's tier; args are read only from tier 2 up */
extern int   ra_hold;    /* errors-only recording: Ruby is told of each call tree that ends */
extern VALUE ra_trace;  /* RuntimeAnalysis::Trace, resolved once the Ruby side is loaded */

/* What rb_protect reports for an exception, CRuby's RUBY_TAG_RAISE. It is not in the public headers
 * and has been 6 since 1.9. A wrapper needs it to tell a raise from a throw, and to carry an
 * exception on with rb_jump_tag: raising it again would send it `backtrace`, which a program that
 * overrides or mocks that would hear, and would fire a second :raise event. */
#define RA_TAG_RAISE 6

/* Carries on the unwind that rb_protect stopped. For a raise, `closing` is first handed the
 * exception, which is still the one in flight when it is done. Does not return. */
NORETURN(void ra_carry_on(int state, void (*closing)(void *ctx, VALUE err), void *ctx));

void Init_ra_wrapper(VALUE mWrapper);

#endif
