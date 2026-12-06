# frozen_string_literal: true

require_relative "nil_origin/rows"
require_relative "nil_origin/named"
require_relative "nil_origin/lifetime"
require_relative "nil_origin/objects"
require_relative "nil_origin/values"
require_relative "nil_origin/provenance"
require_relative "nil_origin/answers"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      WORD_BYTES = 8
      HELD_BYTES = 2 * 1024 * 1024
      MOST = HELD_BYTES / WORD_BYTES
      HOPS = 32
      CAUSES = 8
      NIL = "NilClass"
      CAUSE = ::Exception.instance_method(:cause)
      ROW_CALL, ROW_RETURN, ROW_KWARGS, ROW_UNWIND, ROW_ENTRY, ROW_SHIFT =
        Native.rows.values_at(:call, :return, :kwargs, :unwind, :entry, :shift)

      autoload :Source, File.join(__dir__, "nil_origin/source")
      UNTRACED = "the nil did not come from a recorded call"

      extend Answers

      class << self
        attr_writer :index

        def index
          @index ||= Index.refused("no index was loaded")
        end

        def constant(name)
          Object.const_get(name)
        rescue NameError
          nil
        end
      end

      Call = Struct.new(:tree, :step, :path, :line, :receiver, :at, :nil_arg, :children, :parent, :returned,
                        :returned_nil, :exploded)

      def self.nil_error(error)
        CAUSES.times do
          return error if error.nil? || Recorder.missing(error)&.last == NIL

          error = CAUSE.bind_call(error)
        end
        nil
      end

      def initialize(error, held, paths, root:)
        @called = Recorder.missing(error).first
        @file, @line = Recorder.raise_site(error)
        @held = held
        @paths = paths
        @root = root
      end

      def facts(built)
        @built = built
        node = tree.exploded(@called, @file, @line)
        told = { called: @called, raised_at: place(@file, @line), request: entry }
        told.merge!(traced(node)) if node
        told.merge(source).compact
      end

      private

      def tree
        @tree ||= Tree.new(@held, @paths)
      end

      def entry
        @entry ||= tree.entry
      end

      def source
        left_out = @held.fetch(:left_out)
        { segment: @held.fetch(:segment), rows_left_out: (left_out if left_out.positive?) }
      end

      def traced(node)
        hops = Trail.new(node, @line).hops
        found = provenance.of(node, hops, [@file, @line, @called])
        hops = [] if found.key?(:held_in)
        told = { raised_in: identity(node) }.merge(origin(hops), passed(hops), found)
        told.merge(sentence: sentence(told))
      end

      def provenance
        Provenance.new(world, Told.new(@root))
      end

      def world
        Provenance.world(tree, Objects.new(@held), @paths, NilOrigin.index, @built, Values.new(@held), entry,
                         @root)
      end

      def origin(hops)
        call = hops.reverse.find { |kind, _| kind == :returned }&.last or return {}
        { returned_by: identity(call), returned_at: place(*frame(call)[2, 2]) }
      end

      def passed(hops)
        hops.empty? ? {} : { passed_through: hops.map { |kind, call| __send__(kind, call) } }
      end

      def sentence(told)
        "`#{@called}` was called on nil#{from(told)} in #{told.fetch(:raised_in)}#{during}#{untraced(told)}"
      end

      def from(told)
        return " returned by #{told.fetch(:returned_by)} (#{told.fetch(:returned_at)})," if told.key?(:returned_by)

        " held in #{told.fetch(:held_in)}," if told.key?(:held_in)
      end

      def during
        ", during #{entry}" if entry
      end

      def untraced(told)
        "; #{UNTRACED}" unless told.key?(:returned_by) || told.key?(:held_in)
      end

      def returned(call) = "#{identity(call)} returned nil"

      def received(call) = "#{identity(call)} received nil as argument #{call.nil_arg + 1}"

      def frame(call) = @paths.frame_of(call.path)

      def identity(call) = Named.identity(frame(call), @root)

      def place(file, line)
        "#{file.delete_prefix("#{@root}/")}:#{line}" if file
      end

      class Tree
        TREE_AT = 1
        STEP_AT = 2
        PATH_AT = 3
        LINE_AT = 5
        RECEIVER_AT = 9
        CALL_FIELDS = [TREE_AT, STEP_AT, PATH_AT, LINE_AT, RECEIVER_AT].freeze

        def initialize(held, paths)
          @words = held.fetch(:rows)
          @ids = held.fetch(:ids)
          @paths = paths
          @nil = @ids[NIL]
        end

        def exploded(called, file, line)
          @raise = [@ids[file], line, @ids[called], @nil]
          calls_of(last_unwound || rewrapped).each_value.select(&:exploded).last
        end

        def call(tree, step) = calls_of(tree).fetch(step)

        def entry
          found = nil
          Rows.each(@words) { |kind, at| found = @words.fetch(at + 2) if kind == ROW_ENTRY }
          @ids.key(found)
        end

        private

        def last_unwound
          tree = nil
          Rows.each(@words) { |kind, at| tree = @words.fetch(at + 1) if kind == ROW_UNWIND && raised_here?(at) }
          tree
        end

        def rewrapped
          @raise = @raise.first(2)
          last_unwound
        end

        def raised_here?(at) = @words[at + 4, @raise.size] == @raise

        def calls_of(tree)
          (@built ||= {})[tree] ||= build(tree)
        end

        def build(tree)
          @calls = {}
          @open = []
          Rows.each(@words) { |kind, at| read(kind, at) if @words.fetch(at + 1) == tree }
          @calls
        end

        def read(kind, at)
          case kind
          when ROW_CALL then called(at)
          when ROW_RETURN then returned(at)
          when ROW_UNWIND then unwound(at)
          end
        end

        def called(at)
          fields = CALL_FIELDS.map { |field| @words.fetch(at + field) }
          call = Call.new(*fields, at, nil_argument(at), [])
          @calls[call.step] = attach(call)
        end

        def attach(call)
          call.parent = caller_of(call)
          call.parent.children << call if call.parent
          (@open << call).last
        end

        def caller_of(call)
          above = @paths.caller_of(call.path)&.id
          kept = @open.index { |open| open.path == above }
          @open = kept ? @open.first(kept + 1) : []
          @open.last
        end

        def nil_argument(at) = Rows.arguments(@words, at).first.index(@nil)

        def returned(at)
          call = @calls[@words.fetch(at + 2)] or return
          call.returned = [@words.fetch(at + 3), @words.fetch(at + 4)]
          call.returned_nil = call.returned.first == @nil
        end

        def unwound(at)
          call = @calls[@words.fetch(at + 2)] or return
          call.exploded = raised_here?(at)
        end
      end

      class Trail
        def self.descent(call)
          under = Enumerator.produce(call) { |made| last_nil(made.children) or raise StopIteration }
          under.first(NilOrigin.hops).map { |made| [:returned, made] }
        end

        def self.last_nil(calls) = calls.select(&:returned_nil).last

        def initialize(node, line)
          @node = node
          @line = line
        end

        def hops
          source = returned_into
          source ? Trail.descent(source) : received(@node)
        end

        private

        def returned_into
          in_time.reverse_each.find { |call| call.line == @line } || in_time.last
        end

        def in_time
          @node.children.select { |call| call.returned_nil && call.line <= @line }
        end

        def received(call, room = NilOrigin.hops)
          return [] if call&.nil_arg.nil? || room.zero?

          source = Trail.last_nil(earlier(call))
          [[:received, call], *(source ? Trail.descent(source) : received(call.parent, room - 1))]
        end

        def earlier(call)
          call.parent&.children.to_a.select { |made| made.step < call.step }
        end
      end
    end
  end
end
