# frozen_string_literal: true

# no-unit-test: asserted through call_site_logger_spec.rb, which records from many threads and across a fork.

module RuntimeAnalysis
  module Native
    class CallSiteLogger
      module Streams
        private

        def init_streams(units)
          @units = units
          @mutex = Mutex.new
          @next_tid = @largest = 0
          forget_streams
        end

        def stream_for(step)
          stream = ensure_stream
          return stream unless step == 1

          stream = heal(stream) if stream.sink.disabled?
          stream.tree_count += 1
          stream
        end

        def close_streams
          forked? ? Native.reset_after_fork : @streams.each { |stream| close(stream) }
          forget_streams
        end

        def close(stream)
          @largest = [@largest, stream.sink.largest_request].max
          stream.sink.close
        end

        def ensure_stream
          cached_stream || open_stream_for_current_thread
        end

        def cached_stream
          cache = Thread.current.thread_variable_get(:_ra_stream)
          cache.stream if cache&.epoch.equal?(@epoch) && started_here?
        end

        def open_stream_for_current_thread
          @mutex.synchronize do
            start unless started_here?
            remember(add_stream)
          end
        end

        def add_stream
          reap_dead_streams
          tid = (@next_tid += 1)
          @streams << begin_segment(Stream.new(open_sink(tid), tid, Thread.current, {}, 0))
          @streams.last
        end

        def open_sink(tid)
          @hold ? Sink.hold(@units) : Sink.open(segment_path(tid, 0), @units)
        end

        def reap_dead_streams
          @streams, dead = @streams.partition { |stream| stream.thread.alive? }
          dead.each { |stream| close(stream) }
        end

        def heal(dead)
          @mutex.synchronize do
            retire(dead)
            remember(add_stream)
          end
        end

        def retire(stream)
          remember(nil)
          close(stream)
          @streams.delete(stream)
        end

        def remember(stream)
          Thread.current.thread_variable_set(:_ra_stream, StreamCache.new(@epoch, stream))
          stream
        end

        def start
          forget_streams
          Native.reset_after_fork
          FileUtils.mkdir_p(File.dirname(@base))
          @pid = Process.pid
        end

        def started_here?
          @pid.equal?(Process.pid)
        end

        def forked?
          @pid && !started_here?
        end

        def forget_streams
          @pid = nil
          @streams = []
          @epoch = Object.new
        end
      end
    end
  end
end
