# frozen_string_literal: true

# no-unit-test: build configuration; exercised by compiling the extension and by
# the native call-site logger specs that load the resulting object. What it
# writes off CRuby is asserted by spec/tooling/extconf_spec.rb.

unless RUBY_ENGINE == "ruby"
  targets_rubygems_makes_and_will_not_install_without = "all:\ninstall:\nclean:\n"
  File.write("Makefile", targets_rubygems_makes_and_will_not_install_without)
  return
end

require "mkmf"

def toolchain?
  find_executable(RbConfig::CONFIG["MAKE"] || "make") && try_compile("int main(void) { return 0; }")
rescue StandardError
  false
end

abort(<<~MESSAGE) unless toolchain?

  runtime_analysis records through a C extension on MRI, and building it takes a C compiler and make.
  Install them and install the gem again:

    Debian or Ubuntu   apt-get install build-essential
    Alpine             apk add build-base
    Fedora or RHEL     dnf install gcc make
    macOS              xcode-select --install

MESSAGE

POSIX_HEADERS = %w[pthread.h poll.h unistd.h].freeze

POSIX_HEADERS.each do |header|
  next if have_header(header)

  abort(<<~MESSAGE)

    runtime_analysis's extension needs <#{header}>, which this platform does not have.
    It builds on Linux and macOS. On Windows, run Ruby under WSL.

  MESSAGE
end

NO_STD_SO_RUBYS_HEADERS_COMPILE_AS_RUBY_WAS_BUILT = " -O2 -Wall"
$CFLAGS << NO_STD_SO_RUBYS_HEADERS_COMPILE_AS_RUBY_WAS_BUILT

if (sanitizers = with_config("ra-sanitize"))
  $CFLAGS << " #{sanitizers} -fno-omit-frame-pointer -g -O1"
  $LDFLAGS << " #{sanitizers}"
end

$CFLAGS << " -DRA_ABORT_ON_INVARIANT" if sanitizers || enable_config("ra-abort-on-invariant")

if enable_config("ra-coverage")
  $CFLAGS << " -fprofile-instr-generate -fcoverage-mapping -O0 -g"
  $CFLAGS << " -mllvm -instrprof-atomic-counter-update-all"
  $LDFLAGS << " -fprofile-instr-generate"
end

$CFLAGS << " -DRA_TESTING" if enable_config("ra-testing")

have_library("pthread")

append_cflags("-fvisibility=hidden")

create_makefile("runtime_analysis/native_ext")
