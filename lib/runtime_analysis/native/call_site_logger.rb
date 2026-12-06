# frozen_string_literal: true

require "fileutils"
require "runtime_analysis/recording"
require_relative "rotation_policy"
require "runtime_analysis/platform"
require_relative "call_site_logger/rows"
require_relative "call_site_logger/held"
require_relative "call_site_logger/streams"
require_relative "call_site_logger/segments"
require_relative "call_site_logger/definitions"

module RuntimeAnalysis
  module Native
    class CallSiteLogger
      include Rows
      include Held
      include Streams
      include Segments
      include Definitions

      DICT = Recording.opcode(:dict)
      RETURN = Recording.opcode(:return)
      KWARGS = Recording.opcode(:kwargs)
      UNWIND = Recording.opcode(:unwind)
      ENTRY = Recording.opcode(:entry)
      INNER_ENTRY = Recording.opcode(:inner_entry)
      VALUE = Recording.opcode(:value)
      KEYWORD_VALUE = 2
      ANSWERED = Recording.opcode(:answered)
      PATH = Recording.opcode(:path)
      CALL = Recording.opcode(:call)
      HELD = Recording.opcode(:held)

      RAISE_IDS = Recording.raise_ids

      RING_UNIT_BYTES = 512
      DEFAULT_RING_BYTES = 8 * 1024 * 1024

      MAX_ARGS = 16

      Stream = Struct.new(:sink, :tid, :thread, :ids, :seq, :dict, :paths, :opened_at, :tree_count, :stale)

      StreamCache = Struct.new(:epoch, :stream)

      def initialize(path = nil, recording_dir: nil, rotation: RotationPolicy.new, hold: false,
                     ring: DEFAULT_RING_BYTES)
        @base = path || recording_dir_base(recording_dir) || default_path
        @hold = hold
        @rotation = rotation
        @retain = rotation.retain
        init_streams(ring / RING_UNIT_BYTES)
      end

      def finish!
        @mutex.synchronize { close_streams }
      end

      private

      def write(stream, kind, row)
        stream.sink.write(kind, row)
        maybe_rotate(stream)
      end

      def write_call(stream, dropped_before, row)
        stream.sink.write(CALL, row) if stream.sink.dropped == dropped_before
        maybe_rotate(stream)
      end

      def recording_dir_base(dir)
        dir && File.join(dir, "query_parameters.json")
      end

      def default_path
        "./tmp/runtime_analysis/native_query_parameters.json"
      end
    end
  end
end
