# frozen_string_literal: true

require "runtime_analysis/native/build"

module RuntimeAnalysis
  module Native
    module TestingBuild
      ROOT = File.expand_path("../build", __dir__)

      LOAD_PATH = ["-I", ROOT, "-I", File.expand_path("../../lib", __dir__)].freeze

      def self.root = ROOT

      def self.load_path = LOAD_PATH

      def self.built?
        !Dir.glob(File.join(ROOT, "#{Build.feature}.*")).empty?
      end

      def testing_build_root = ROOT

      def testing_load_path = LOAD_PATH

      abort(<<~MESSAGE) unless built?

        The specs run on the extension's testing build, which is not built for Ruby #{RUBY_VERSION} on #{RUBY_PLATFORM}.
        Build it, and the build a program is recorded with, by running in the gem's directory:

          bundle exec rake compile

      MESSAGE

      $LOAD_PATH.unshift(root)
    end
  end
end
