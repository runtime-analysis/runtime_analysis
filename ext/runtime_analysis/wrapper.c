#include "wrapper.h"
#include "fast.h"
#include <errno.h>
#include <poll.h>
#include <sched.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/*
 * The wrapper in front of each recorded method. Ruby's installer prepends an empty module onto a
 * class and, for each method to record, calls Wrapper.install(mod, name, id). That keeps the
 * method's registry id on the module, in an ivar keyed by the method's name, and defines the one C
 * function ra_wrapper as that method, taking (argc, argv, self).
 *
 * On a call, ra_wrapper finds its id from the frame: rb_frame_method_id_and_class gives the name of
 * the method running and the module that defines it, which is the prepended one. A call it has
 * recorded before is handed to ra_fast_call, which writes the rows and calls super. Any other call
 * is given to the Ruby recorder, which returns a token, and the wrapper calls super itself and
 * hands the token back when the call ends, whether it returns or raises.
 *
 * Super is called with argv as it arrived, so no argument is copied and the block is carried
 * through. Whenever something is missing, an id or the recorder or a state, the wrapper calls
 * super and does nothing else. It never raises into the program it records.
 */

int          ra_enabled = 0;
int          ra_tier    = 1;
int          ra_hold    = 0;
VALUE        ra_trace   = Qnil;
static ID    id_ra_ids;         /* ivar: method-name symbol -> registry id, per wrapper module */
static ID    id_before;         /* Trace.record_before_native */
static ID    id_unwrapped;      /* Trace.unwrapped */
static ID    id_visibility_changed;
static ID    id_finish;         /* Trace.record_finish */
static ID    id_method_missing; /* its first argument is the name asked for, read at every tier */
static ID    id_exit;           /* Trace.record_exit */
static ID    id_raised_in;      /* Trace.raised_in */
static ID    id_displaced;      /* Trace.call_displaced */
static long  ra_displaced = 0;  /* wrappers dropped with their old definition noted, see call_displaced */

/* Split argv into the positional array and the trailing keyword hash exactly as the Ruby wrapper's
 * `*args, **kwargs` did, so the recorder reads the same tier-2/3 arg classes and kwargs row. Only done
 * from tier 2 up; tier 1 reads no arguments, so it allocates nothing here. */
static void split_args(int argc, VALUE *argv, VALUE *args, VALUE *kwargs) {
  int posc = argc;
  *kwargs = Qnil;
  if (argc > 0 && rb_keyword_given_p()) {
    *kwargs = argv[argc - 1];
    posc = argc - 1;
  }
  *args = rb_ary_new_from_values(posc, argv);
}

struct super_ctx { int argc; VALUE *argv; VALUE token; int finished; };

static VALUE forward_super(VALUE p) {
  struct super_ctx *c = (struct super_ctx *)p;
  VALUE result = rb_call_super_kw(c->argc, c->argv, RB_PASS_CALLED_KEYWORDS);
  c->finished = 1;
  rb_funcall(ra_trace, id_finish, 3, c->token, Qnil, result);
  return result;
}

void ra_carry_on(int state, void (*closing)(void *ctx, VALUE err), void *ctx) {
  if (state == RA_TAG_RAISE) {
    VALUE err = rb_errinfo();
    /* Errors-only: the object the raise is unwinding through is kept until the request ends, so
     * that a record only it holds is still there when the tracker asks where a nil came from. Only
     * a raise comes here; a call that returns does not. */
    if (ra_hold) rb_funcall(ra_trace, id_raised_in, 2, rb_current_receiver(), err);
    closing(ctx, err);
    rb_set_errinfo(err);
  }
  rb_jump_tag(state);
}

static void finish_raised(void *p, VALUE err) {
  struct super_ctx *c = (struct super_ctx *)p;
  if (c->finished) return;
  c->finished = 1;
  rb_funcall(ra_trace, id_finish, 3, c->token, err, Qnil);
}

static VALUE guarded_super(VALUE p) {
  int state = 0;
  VALUE result = rb_protect(forward_super, p, &state);
  if (state) ra_carry_on(state, finish_raised, (void *)p);
  return result;
}

/* Only a raise is finished above. A block's return, a break or a throw unwinds through the wrapper
 * too, and would leave this call open on the tree with every later call nested under it. */
static VALUE close_abandoned(VALUE p) {
  struct super_ctx *c = (struct super_ctx *)p;
  if (!c->finished) rb_funcall(ra_trace, id_exit, 0);
  return Qnil;
}

static VALUE just_super(int argc, VALUE *argv) {
  return rb_call_super_kw(argc, argv, RB_PASS_CALLED_KEYWORDS);
}

static VALUE trace_module(void) {
  if (NIL_P(ra_trace)) {
    ra_trace = rb_const_get(rb_const_get(rb_cObject, rb_intern("RuntimeAnalysis")), rb_intern("Trace"));
  }
  return ra_trace;
}

/* A wrapper that has been removed from its module can still be called, through a Method taken while
 * it was in place. rspec-mocks takes one before it stubs a method, and and_call_original calls it
 * from inside the stub. The wrapper's super would then reach the stub, which calls the handle again,
 * until the stack runs out. So a dropped wrapper is told the definition it was dropped from
 * (wrapper_displace, below) and the Ruby side runs that, recorded as a call to it. */
static VALUE call_displaced(VALUE displaced, int argc, VALUE *argv, VALUE self) {
  VALUE *forwarded = ALLOCA_N(VALUE, argc + 2);
  forwarded[0] = displaced;
  forwarded[1] = self;
  if (argc > 0) MEMCPY(forwarded + 2, argv, VALUE, argc);

  VALUE block = rb_block_given_p() ? rb_block_proc() : Qnil;
  return rb_funcall_with_block_kw(trace_module(), id_displaced, argc + 2, forwarded, block,
                                  RB_PASS_CALLED_KEYWORDS);
}

static VALUE ra_wrapper(int argc, VALUE *argv, VALUE self) {
  /* With tracing off and nothing displaced, which is nearly always, this is the whole cost. */
  if (!ra_enabled && ra_displaced == 0) return just_super(argc, argv);

  ID mid;
  VALUE defklass;
  if (!rb_frame_method_id_and_class(&mid, &defklass)) return just_super(argc, argv);

  VALUE ids = rb_ivar_get(defklass, id_ra_ids);
  VALUE id  = NIL_P(ids) ? Qnil : rb_hash_aref(ids, ID2SYM(mid));
  if (NIL_P(id)) return just_super(argc, argv);
  if (!FIXNUM_P(id)) return call_displaced(id, argc, argv, self);
  if (!ra_enabled) return just_super(argc, argv);

  ra_state *st = NULL;
  ra_site from = { NULL, 0, 0, 0 };
  long method = FIX2LONG(id);
  if (ra_fast_method(method) && (st = ra_state_current())) {
    VALUE result = ra_fast_call(st, method, &from, argc, argv, self);
    if (result != Qundef) return result;
    st->last_path_id = 0;
  }

  VALUE args = Qnil, kwargs = Qnil;
  if (ra_tier >= 2 || mid == id_method_missing || ra_probed_method(method)) split_args(argc, argv, &args, &kwargs);

  ra_slow_calls++;
  VALUE token = rb_funcall(ra_trace, id_before, 4, id, self, args, kwargs);
  if (st) st->kept = 0;
  if (NIL_P(token)) return just_super(argc, argv);
  if (st && ra_site_known(&from)) ra_fast_remember(st, from.file, from.line);

  struct super_ctx ctx = { argc, argv, token, 0 };
  return rb_ensure(guarded_super, (VALUE)&ctx, close_abandoned, (VALUE)&ctx);
}

/* Install ra_wrapper as `name` on `mod`, remembering that name's registry id on the module. Called by
 * the Ruby wrapper once per target method; visibility is set by the Ruby side afterwards. */
static VALUE wrapper_install(VALUE self, VALUE mod, VALUE name, VALUE id) {
  ID mid = rb_to_id(name);
  VALUE ids = rb_ivar_get(mod, id_ra_ids);
  if (NIL_P(ids)) {
    ids = rb_hash_new();
    rb_ivar_set(mod, id_ra_ids, ids);
  }
  VALUE was = rb_hash_aref(ids, ID2SYM(mid));
  if (!NIL_P(was) && !FIXNUM_P(was)) ra_displaced--;
  rb_hash_aset(ids, ID2SYM(mid), id);
  rb_define_method_id(mod, mid, ra_wrapper, -1);
  return Qnil;
}

/* The Ruby wrapper is about to remove `name` from `mod`. In place of the registry id the name now
 * holds [id, original], which ra_wrapper hands to call_displaced. wrapper_install puts the id back. */
static VALUE wrapper_displace(VALUE self, VALUE mod, VALUE name, VALUE original) {
  VALUE ids = rb_ivar_get(mod, id_ra_ids);
  if (NIL_P(ids)) return Qnil;

  VALUE key = ID2SYM(rb_to_id(name));
  VALUE id  = rb_hash_aref(ids, key);
  if (!FIXNUM_P(id)) return Qnil;

  rb_hash_aset(ids, key, rb_assoc_new(id, original));
  ra_displaced++;
  return Qnil;
}

/* start(tier, gate = nil, fast = true, hold = false): the wrappers record from now on. `gate` is
 * adaptive mode's, or nil when every call is kept. `fast` is false for a gate that only Ruby can
 * ask, and every call then goes through Ruby. `hold` is true in errors-only recording, where Ruby
 * is told of each tree that ends. */
static VALUE wrapper_start(int argc, VALUE *argv, VALUE self) {
  VALUE tier, gate, fast, hold;
  rb_scan_args(argc, argv, "13", &tier, &gate, &fast, &hold);

  ra_tier = NUM2INT(tier);
  ra_hold = RTEST(hold);
  ra_fast_start(gate, argc < 3 || RTEST(fast));
  trace_module();
  ra_enabled = 1;
  return Qnil;
}

/* stop: every wrapper passes its call straight through. */
static VALUE wrapper_stop(VALUE self) {
  ra_enabled = 0;
  return Qnil;
}

/* Module#define_method for every module, with any wrapper of ours among the bodies swapped for the
 * method it wraps, so that `define_method(:html, Nokogiri.method(:HTML4))` copies the real method.
 *
 * It is written here because define_method reads the frame that called it, to see whether `private`
 * is in force there. A Ruby method in between is a frame of its own, with nothing in force, and
 * every method defined under `private` came out public. A C frame is passed over. */
static VALUE lookup_define_method(int argc, VALUE *argv, VALUE self) {
  if (argc < 2) return just_super(argc, argv);

  VALUE swapped = rb_funcall(trace_module(), id_unwrapped, 1, rb_ary_new_from_values(argc - 1, argv + 1));
  Check_Type(swapped, T_ARRAY); /* anything else read as an Array is a crash in the host's define_method */
  VALUE *forwarded = ALLOCA_N(VALUE, argc);
  forwarded[0] = argv[0];
  for (int i = 1; i < argc; i++) forwarded[i] = rb_ary_entry(swapped, i - 1);

  VALUE defined = just_super(argc, forwarded);
  RB_GC_GUARD(swapped);
  return defined;
}

/* Module#public, #private and #protected, and the two for class methods. A wrapper is given its
 * method's visibility when the class is defined. A change made later by name, after the class body
 * has closed, has to reach the wrapper too, or `Issue.send(:public, :hidden)` leaves the method as
 * private as its wrapper still is. With no names these set the visibility of what follows in the
 * caller's frame, which a Ruby method here would take for itself. A C frame is passed over. */
static VALUE lookup_visibility(int argc, VALUE *argv, VALUE self) {
  VALUE result = just_super(argc, argv);
  if (argc > 0 && ra_enabled) rb_funcall(trace_module(), id_visibility_changed, 1, self);
  return result;
}

/* lookups_on(mod): defines on `mod` the six methods above. Each is given the visibility Ruby gives
 * its own: public, private and protected are private methods of Module. */
static VALUE wrapper_lookups_on(VALUE self, VALUE mod) {
  rb_define_method(mod, "define_method", lookup_define_method, -1);
  rb_define_private_method(mod, "public", lookup_visibility, -1);
  rb_define_private_method(mod, "private", lookup_visibility, -1);
  rb_define_private_method(mod, "protected", lookup_visibility, -1);
  rb_define_method(mod, "public_class_method", lookup_visibility, -1);
  rb_define_method(mod, "private_class_method", lookup_visibility, -1);
  return Qnil;
}

void Init_ra_wrapper(VALUE mWrapper) {
  id_ra_ids = rb_intern("@__ra_ids");
  id_before = rb_intern("record_before_native");
  id_finish = rb_intern("record_finish");
  id_displaced = rb_intern("call_displaced");
  id_method_missing = rb_intern("method_missing");
  id_exit = rb_intern("record_exit");
  id_raised_in = rb_intern("raised_in");
  id_unwrapped = rb_intern("unwrapped");
  id_visibility_changed = rb_intern("visibility_changed");
  rb_global_variable(&ra_trace);   /* keep the cached module marked and updated across GC compaction */

  rb_define_singleton_method(mWrapper, "install", wrapper_install, 3);
  rb_define_singleton_method(mWrapper, "displace", wrapper_displace, 3);
  rb_define_singleton_method(mWrapper, "lookups_on", wrapper_lookups_on, 1);
  rb_define_singleton_method(mWrapper, "start", wrapper_start, -1);
  rb_define_singleton_method(mWrapper, "stop", wrapper_stop, 0);
}
