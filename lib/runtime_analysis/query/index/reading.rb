# frozen_string_literal: true

require "runtime_analysis/recording"
require_relative "reading/frame"
require_relative "reading/path"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        Arg = Struct.new(:klass, :oid)
        Call = Struct.new(:uuid, :step, :call_file, :call_line, :container, :callee,
                          :tier, :argc, :receiver_oid, :args, :path, :inferred, keyword_init: true)
        Return = Struct.new(:uuid, :step, :klass, :oid, :elements, keyword_init: true)
        Kwarg = Struct.new(:name, :klass, :oid)
        Kwargs = Struct.new(:uuid, :step, :tier, :kw_argc, :kwargs, keyword_init: true)
        Unwind = Struct.new(:uuid, :step, :klass, :file, :line, :missing, :receiver, keyword_init: true)
        Entry = Struct.new(:uuid, :identity, keyword_init: true)
        InnerEntry = Struct.new(:uuid, :identity, keyword_init: true)
        Value = Struct.new(:uuid, :step, :role, :key, :print, keyword_init: true)
        Answered = Struct.new(:uuid, :step, :name, keyword_init: true)

        KINDS = { arg: Arg, call: Call, return: Return, kwarg: Kwarg, kwargs: Kwargs, unwind: Unwind, entry: Entry,
                  inner_entry: InnerEntry, value: Value, answered: Answered, frame: Frame }.freeze
        UNKNOWN_PATH = Path.new(nil, nil, Frame.new("", false, "", "", nil), "", nil)

        attr_reader :streams, :runs

        def self.load(dir)
          new(dir)
        end

        def self.row(kind, *, **) = KINDS.fetch(kind).new(*, **)
        def self.segments(dir) = Stream.native_streams(dir).flat_map(&:paths)
        def self.trees(rows) = rows.reduce(TreeBuilder.new, :<<).trees

        def initialize(dir)
          @dir = dir
          @streams = Stream.discover(dir)
          @runs = Recording.runs(dir)
        end

        def trees
          @trees ||= recorded.reject { |tree| reruns.superseded?(tree) }
        end

        def superseded = recorded.size - trees.size

        def declared = Declared.newest(@dir, runs)

        def errors_only?
          segments = streams.flat_map(&:paths)
          segments.any? && segments.all? { |segment| Stream.held?(segment) }
        end

        def spec_trees = trees.select(&:spec?)
        def run_trees = trees.select(&:run?)

        private

        def recorded
          @recorded ||= streams.flat_map { |stream| build(stream) }
        end

        def reruns
          @reruns ||= Reruns.new(recorded)
        end

        def build(stream)
          Reading.trees(stream.to_enum(:each_row)).each { |tree| tree.run = runs[tree.pid] }
        end
      end
    end
  end
end

require_relative "reading/stream"
require_relative "reading/tree_builder"
require_relative "reading/reruns"
require_relative "reading/declared"
