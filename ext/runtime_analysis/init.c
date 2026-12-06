#include <ruby.h>
#include "state.h"
#include "names.h"
#include "novelty.h"
#include "sink.h"
#include "fast.h"
#include "wrapper.h"
#include "os.h"

/* The extension is RuntimeAnalysis::Native and the two classes of RuntimeAnalysis::Trace that the
 * wrapper reads on every call. sink.h says which file holds what. */
RUBY_FUNC_EXPORTED void Init_native_ext(void) {
  VALUE mRoot = rb_define_module("RuntimeAnalysis");
  VALUE mNative = rb_define_module_under(mRoot, "Native");
  VALUE mTrace = rb_define_module_under(mRoot, "Trace");

  /* Native::Sink is a stream. Native::Wrapper is what the recorder tells the wrappers. */
  VALUE mWrapper = rb_define_module_under(mNative, "Wrapper");

  Init_ra_state(mTrace);
  Init_ra_novelty(mTrace);
  Init_ra_names();
  Init_ra_sink(mNative);
  Init_ra_fast(mWrapper);
  Init_ra_wrapper(mWrapper);

  /* Native::Testing is what the gem's own specs steer the extension by. Only the build made for
   * them has it: see os.h. */
#ifdef RA_TESTING
  VALUE mTesting = rb_define_module_under(mNative, "Testing");
  Init_ra_state_testing(mTesting);
  Init_ra_ring_testing(mTesting);
  Init_ra_fast_testing(mTesting);
  Init_ra_os(mTesting);
#endif
}
