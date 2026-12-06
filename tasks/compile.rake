# frozen_string_literal: true

require "runtime_analysis/native/build"

EXT_DIR = "ext/runtime_analysis"
DLEXT = RbConfig::CONFIG["DLEXT"]
EXT_BUNDLE = "lib/#{RuntimeAnalysis::Native::Build.feature}.#{DLEXT}".freeze
EXT_BUILDS = "lib/runtime_analysis/native_ext"

TESTING_BUILDS = "spec/build"
TESTING_BUNDLE = "#{TESTING_BUILDS}/#{RuntimeAnalysis::Native::Build.feature}.#{DLEXT}".freeze
TESTING = %w[--enable-ra-testing].freeze

desc "Compile the native extension for the current Ruby: the build a program is recorded with into lib/, " \
     "and the one the specs run on into spec/build/"
task(:compile) { compile_builds_plain_last }

desc "Remove native extension build artifacts, including every Ruby's installed build"
task :clobber_native do
  rm_f Dir.glob("#{EXT_DIR}/**/*.{o,#{DLEXT}}") + ["#{EXT_DIR}/Makefile", "#{EXT_DIR}/mkmf.log"]
  rm_f Dir.glob("#{EXT_BUILDS}.*")
  rm_rf [EXT_BUILDS, TESTING_BUILDS, "#{EXT_DIR}/runtime_analysis"]
end

def compile_extension(arguments, into:)
  make_extension(arguments)
  rename_over_bundle(newest_build, into)
end

def make_extension(arguments)
  Dir.chdir(EXT_DIR) do
    ruby "extconf.rb", *arguments
    sh "#{make_command} clean"
    sh make_command
  end
end

def make_command = RbConfig::CONFIG["MAKE"] || "make"

def newest_build
  Dir.glob("#{EXT_DIR}/**/*.#{DLEXT}").reject { |f| f.include?(".dSYM") }.max_by { |f| File.mtime(f) }
end

def compile_builds_plain_last
  compile_extension(TESTING, into: TESTING_BUNDLE)
  compile_extension([], into: EXT_BUNDLE)
end

def rename_over_bundle(built, bundle)
  staged = "#{bundle}.new"
  mkdir_p File.dirname(bundle)
  cp built, staged
  mv staged, bundle
end
