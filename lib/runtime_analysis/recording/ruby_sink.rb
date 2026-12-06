# frozen_string_literal: true

require "json"
require "fileutils"
require_relative "opcodes"
require_relative "raise_ids"
require "runtime_analysis/recording"

module RuntimeAnalysis
  module Recording
    class RubySink
      module Tails
        MAX_ARGS = 16
        KEYWORD_VALUE = 2

        private

        def arg_tail(arg_classes, receiver_id, arg_ids)
          return tier3_tail(arg_classes.to_a, receiver_id, arg_ids) if receiver_id
          return if arg_classes.nil? || arg_classes.empty?

          [2, arg_classes.size, *arg_classes.first(MAX_ARGS).map { |name| intern(name) }]
        end

        def tier3_tail(classes, receiver_id, arg_ids)
          kept = classes.first(MAX_ARGS).each_with_index.flat_map { |name, at| [intern(name), arg_ids.fetch(at)] }
          [3, classes.size, receiver_id, *kept]
        end

        def kwarg_entries(kwarg_classes, kwarg_ids)
          kwarg_classes.first(MAX_ARGS).flat_map do |name, klass|
            pair = [intern(name), intern(klass)]
            kwarg_ids ? pair << kwarg_ids.fetch(name) : pair
          end
        end

        def element_tail(elements)
          return unless elements

          count, pairs = elements
          [count, *pairs.first(MAX_ARGS).flat_map { |name, id| [intern(name), id] }]
        end
      end

      include Opcodes
      include Tails

      FILE = "query_parameters.json"
      FLUSH_EVERY = 100

      def initialize(recording_dir)
        @path = File.join(recording_dir, FILE)
        @dict = {}
        @defined = Set.new
        @unflushed = 0
        @mutex = Mutex.new
      end

      # rubocop:disable Metrics/ParameterLists -- hot path: a row object would be allocated for every recorded call
      def log_call(stack_uuid:, step:, path:, call_file:, call_line:, arg_classes: nil, receiver_id: nil, arg_ids: nil)
        record do
          [CALL, tree(stack_uuid), step, route(path), intern(call_file), call_line || -1,
           *arg_tail(arg_classes, receiver_id, arg_ids)]
        end
      end
      # rubocop:enable Metrics/ParameterLists

      def log_return(stack_uuid:, step:, return_class:, return_id:, elements: nil)
        record { [RETURN, tree(stack_uuid), step, intern(return_class), return_id, *element_tail(elements)] }
      end

      def log_kwargs(stack_uuid:, step:, kwarg_classes:, kwarg_ids: nil)
        record do
          [KWARGS, tree(stack_uuid), step, kwarg_ids ? 3 : 2, kwarg_classes.size,
           *kwarg_entries(kwarg_classes, kwarg_ids)]
        end
      end

      def log_unwind(stack_uuid:, step:, exception_class:, raised_at: nil, missing: nil)
        record do
          [UNWIND, tree(stack_uuid), step, intern(exception_class),
           *RaiseIds.of(raised_at, missing) { |string| intern(string) }]
        end
      end

      def log_entry(stack_uuid:, entry_point:)
        record { [ENTRY, tree(stack_uuid), intern(entry_point)] }
      end

      def log_inner_entry(stack_uuid:, identity:)
        record { [INNER_ENTRY, tree(stack_uuid), intern(identity)] }
      end

      def log_answered(stack_uuid:, step:, name:)
        record { [ANSWERED, tree(stack_uuid), step, intern(name)] }
      end

      # rubocop:disable Metrics/ParameterLists -- hot path: a row object would be allocated for every probed value
      def log_value(stack_uuid:, step:, role:, key:, how:, print:)
        record { [VALUE, tree(stack_uuid), step, role, role == KEYWORD_VALUE ? intern(key) : key, how, print] }
      end
      # rubocop:enable Metrics/ParameterLists

      def finish!
        @mutex.synchronize { close if @file }
      end

      private

      def tree(number) = "#{Process.pid}-#{number}"

      def route(path)
        define(path) if undefined?(path)
        path.id
      end

      def define(path)
        define(path.parent) if undefined?(path.parent)
        @defined << path.id
        write path_row(path)
      end

      def undefined?(path) = path && !@defined.include?(path.id)

      def path_row(path)
        [PATH, path.id, path.parent&.id || 0, *frame_fields(path.frame), intern(path.call_file), path.call_line || -1]
      end

      def frame_fields((klass, name, file, line, class_method))
        [intern(klass), class_method, intern(name), intern(file), line || -1]
      end

      def intern(string)
        @dict.fetch(string) { intern_new(string) }
      end

      def intern_new(string)
        id = @dict.size
        @dict[string] = id
        write [DICT, id, string]
        id
      end

      def close
        @file.close
        @file = nil
      end

      def write(row)
        file.puts JSON.dump(row)
      end

      def record
        @mutex.synchronize do
          write yield
          @unflushed += 1
          flush unless @unflushed < FLUSH_EVERY
        end
      end

      def flush
        file.flush
        @unflushed = 0
      end

      def file
        @file ||= open_file
      end

      def open_file
        FileUtils.mkdir_p(File.dirname(@path))
        File.new(@path, "a").tap { |f| f.puts JSON.dump(Recording.format_header) }
      end
    end
  end
end
