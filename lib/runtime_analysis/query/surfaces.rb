# frozen_string_literal: true

# no-unit-test: it names the namespace and the two entries the ra binary calls; nothing loads every surface,
# and without_the_recorder_spec.rb asserts both entries through Query.cli and Query.setup.

module RuntimeAnalysis
  module Query
    module Surfaces
      def self.cli(argv) = Cli.run(argv)

      def self.setup(argv, out) = Setup.command(argv, out)
    end
  end
end
