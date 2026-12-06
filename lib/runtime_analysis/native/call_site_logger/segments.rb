# frozen_string_literal: true

# no-unit-test: asserted through call_site_logger_spec.rb, which rolls segments and caps what a recording keeps.

module RuntimeAnalysis
  module Native
    class CallSiteLogger
      module Segments
        UNDER_EVERY_LIMIT = -Platform.unbounded

        private

        def free_segment_path(stream)
          stream.seq = free_seq(stream.tid, stream.seq)
          segment_path(stream.tid, stream.seq)
        end

        def free_seq(tid, seq)
          taken_seqs(tid).inject(seq) { |free, taken| taken == free ? free + 1 : free }
        end

        def taken_seqs(tid)
          stream = stream_path(tid)
          matching_segments.select { |file| file.rpartition(".").first == stream }.map { |file| seq_of(file) }.sort
        end

        def segment_path(tid, seq)
          "#{stream_path(tid)}.#{seq}"
        end

        def stream_path(tid)
          "#{@base}.#{Process.pid}.#{tid}"
        end

        def maybe_rotate(stream)
          return if @hold

          age = Platform.monotonic_seconds - stream.opened_at
          roll!(stream) if @rotation.roll?(bytes: segment_bytes(stream), age: age, trees: stream.tree_count)
        end

        def segment_bytes(stream)
          bytes = stream.sink.bytes_written
          stream.stale = nil if stream.stale && bytes < stream.stale
          stream.stale ? UNDER_EVERY_LIMIT : bytes
        end

        def roll!(stream)
          stream.seq += 1
          stream.sink.roll(segment_path(stream.tid, stream.seq))
          begin_segment(stream).stale = stream.sink.bytes_written
          enforce_retain!
        end

        def begin_segment(stream)
          forget_definitions(stream)
          stream.opened_at = Platform.monotonic_seconds
          stream.tree_count = 0
          stream
        end

        def forget_definitions(stream)
          stream.dict = {}
          stream.paths = []
        end

        def enforce_retain!
          return unless @retain

          segments = matching_segments
          evict_oldest_closed(closed_segments(segments), segments.sum { |file| File.size(file) })
        end

        def matching_segments
          Dir.glob("#{@base}.*").select { |file| file.match?(/\.\d+\.\d+\.(?:0|[1-9]\d*)\z/) }
        end

        def closed_segments(segments)
          segments
            .group_by { |file| file.rpartition(".").first }
            .flat_map { |_stream, files| files - [files.max_by { |file| seq_of(file) }] }
            .sort_by { |file| [File.mtime(file), seq_of(file)] }
        end

        def evict_oldest_closed(closed, total)
          closed.each do |f|
            break if total <= @retain

            total -= File.size(f)
            File.delete(f)
          end
        end

        def seq_of(file)
          Integer(file.rpartition(".").last)
        end
      end
    end
  end
end
