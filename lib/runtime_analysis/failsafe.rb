# frozen_string_literal: true

module RuntimeAnalysis
  module Failsafe
    LIMIT = 10
    FAILED = Object.new.freeze

    INTERNAL = [StandardError, ScriptError, SystemStackError].freeze

    RAISES_FROM_OTHER_THREADS_DEFERRED = { Object => :never }.freeze

    FIRST = "runtime_analysis: an error inside the recorder was caught and the program carries on: %s. " \
            "Later ones are counted in RuntimeAnalysis.stats[:errors] and not reported."
    OFF = "runtime_analysis: %d errors inside the recorder, the last %s. Recording is off for process %d."
    HOST = "runtime_analysis: the block given to RuntimeAnalysis.reported raised and its error was caught: %s. " \
           "Later ones are counted in RuntimeAnalysis.stats[:hook_errors] and not reported."

    @errors = 0
    @host_errors = 0
    @off = false

    class << self
      attr_accessor :strict
      attr_reader :errors, :last

      def guard
        Thread.handle_interrupt(RAISES_FROM_OTHER_THREADS_DEFERRED) do
          yield
        rescue *INTERNAL => e
          caught(e)
        end
      end

      def masked(&)
        Thread.handle_interrupt(RAISES_FROM_OTHER_THREADS_DEFERRED, &)
      end

      def rescued
        yield
      rescue *INTERNAL => e
        caught(e)
      end

      def attempt(fallback = nil, &)
        result = guard(&)
        FAILED.equal?(result) ? fallback : result
      end

      def host(&)
        Thread.handle_interrupt(RAISES_FROM_OTHER_THREADS_DEFERRED) { hosted(&) }
      end

      def off? = @off

      def failed = FAILED

      def frames = FRAMES

      def limit = LIMIT

      def reset
        @errors = 0
        @host_errors = 0
        @off = false
        @last = nil
      end

      def stats
        { errors: @errors, switched_off: @off, last_error: (describe(@last) if @last), hook_errors: @host_errors }
      end

      def report(line)
        io = $stderr
        io.respond_to?(:write_nonblock) ? io.write_nonblock("#{line}\n") : io.write("#{line}\n")
      rescue *INTERNAL
        nil
      end

      private

      def hosted
        yield
      rescue *INTERNAL => e
        @host_errors += 1
        report(format(HOST, describe(e))) if @host_errors == 1
        FAILED
      end

      def caught(error)
        raise if strict

        count(error)
        FAILED
      end

      def count(error)
        @errors += 1
        @last = error
        report(format(FIRST, describe(error))) if @errors == 1
        switch_off if @errors == LIMIT
      end

      def switch_off
        @off = true
        stop_recording
        report(format(OFF, @errors, describe(@last), Process.pid))
      end

      def stop_recording
        Trace.stop
      rescue *INTERNAL
        nil
      end

      def describe(error)
        place = error.backtrace&.first
        place ? "#{error.class} at #{place}" : error.class.to_s
      end
    end

    FRAMES = masked { caller_locations(0).size } - caller_locations(0).size
  end
end
