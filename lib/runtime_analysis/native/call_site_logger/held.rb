# frozen_string_literal: true

# no-unit-test: asserted through call_site_logger_hold_spec.rb, which keeps and discards requests.

module RuntimeAnalysis
  module Native
    class CallSiteLogger
      module Held
        def keep_held
          stream = cached_stream
          return false unless stream&.sink&.keep(free_segment_path(stream))

          stream.seq += 1
          enforce_retain!
          true
        end

        def discard_held
          cached_stream&.sink&.discard
        end

        def held(most)
          stream = cached_stream or return nil
          words, left_out = stream.sink.held(most)
          { rows: words.unpack("q*"), left_out: left_out, ids: stream.ids,
            segment: File.basename(free_segment_path(stream)) }
        end

        def largest_request
          @mutex.synchronize { [@largest, *@streams.map { |stream| stream.sink.largest_request }].max }
        end
      end
    end
  end
end
