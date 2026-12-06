# frozen_string_literal: true

require "json"
require "runtime_analysis/errors"
require_relative "dict"
require_relative "rows"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        class Stream
          SEGMENT = /\Aquery_parameters\.json\.(\d+)\.(\d+)\.(\d+)\z/
          FALLBACK = "query_parameters.json"
          HELD = "[#{Recording.opcode(:held)},".freeze

          attr_reader :pid, :tid, :paths

          Segment = Struct.new(:pid, :tid, :seq, :path)

          def self.discover(dir)
            fallback_streams(dir) + native_streams(dir).sort_by { |stream| [stream.pid, stream.tid] }
          end

          def self.native_streams(dir)
            segments = Dir.children(dir).filter_map { |name| segment(dir, name) }
            segments.group_by { |seg| [seg.pid, seg.tid] }.map { |(pid, tid), segs| from_segments(pid, tid, segs) }
          end

          def self.fallback_streams(dir)
            path = File.join(dir, FALLBACK)
            File.exist?(path) ? [new(pid: nil, tid: nil, paths: [path])] : []
          end

          def self.segment(dir, name)
            match = SEGMENT.match(name)
            Segment.new(*match.captures.map(&:to_i), File.join(dir, name)) if match
          end

          def self.held?(path)
            File.foreach(path).any? { |row| row.start_with?(HELD) }
          end

          def self.from_segments(pid, tid, segments)
            new(pid: pid, tid: tid, paths: segments.sort_by(&:seq).map(&:path))
          end

          def initialize(pid:, tid:, paths:)
            @pid = pid
            @tid = tid
            @paths = paths
          end

          def each_row(&)
            dict = Dict.new(pid: pid)
            paths.each { |path| each_line(path) { |raw| yield_decoded(raw, dict, &) } }
          end

          private

          def each_line(path)
            File.foreach(path) do |line|
              row = parse(line)
              yield row if row
            end
          end

          def parse(line)
            JSON.parse(line)
          rescue Errors.unreadable_json
            nil
          end

          def yield_decoded(raw, dict)
            decoded = Rows.decode(raw, dict)
            yield decoded if decoded
          end
        end
      end
    end
  end
end
