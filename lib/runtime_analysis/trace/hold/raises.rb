# frozen_string_literal: true

module RuntimeAnalysis
  module Trace
    class Hold
      class Raises
        NIL = "NilClass"

        def initialize(request)
          @request = request
          @point = TracePoint.new(:raise) { |raised| Failsafe.attempt { heard(raised) } }
        end

        def listen = @point.enable(target_thread: Thread.current)

        def stop = @point.disable

        def heard(raised)
          error = raised.raised_exception
          return unless Recorder.missing(error)&.last == NIL

          frame = raised.binding
          frame.local_variables.each { |name| @request.keep(frame.local_variable_get(name), error) }
        end
      end
    end
  end
end
