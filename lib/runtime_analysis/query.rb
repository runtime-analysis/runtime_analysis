# frozen_string_literal: true

# no-unit-test: without_the_recorder_spec.rb asserts each entry, loaded with no recorder

require_relative "version"
require_relative "query/index"
require_relative "query/report"
require_relative "query/project"
require_relative "recording"
require_relative "query/tools"
require_relative "query/surfaces"

module RuntimeAnalysis
  module Query
    def self.load(dir) = Index.load(dir)

    def self.segments(dir) = Index.segments(dir)

    def self.recording_format
      Recording.format_header.last
    end

    def self.cli(argv)
      require "runtime_analysis/query/surfaces/cli"
      Surfaces.cli(argv)
    end

    def self.setup(argv, out)
      require "runtime_analysis/query/surfaces/setup"
      Surfaces.setup(argv, out)
    end
  end
end
