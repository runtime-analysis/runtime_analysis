# frozen_string_literal: true

require "runtime_analysis/failsafe"
require_relative "hold/telling"
require_relative "hold/unwound"
require_relative "hold/raises"
require_relative "recorder"
require_relative "hold/requests"

module RuntimeAnalysis
  module Trace
    class Hold
      SIGNALS = %i[raise tracker].freeze
      SCOPE = :scope
      KEY = :_ra_hold
      Request = Struct.new(:hold, :owner, :open, :failed, :raised, :unwound, :raises)

      class Request
        def keep(object, error)
          (self.unwound ||= Unwound.new).add(object, error) if owner
        end
      end

      attr_reader :kept

      def self.requests = Requests

      def initialize(logger:, signal: :raise, warn_untold: false)
        @logger = logger
        @kept = 0
        @telling = Telling.new(warn_untold)
        self.signal = signal
      end

      def signal=(signal)
        raise ArgumentError, unknown(signal) unless SIGNALS.include?(signal)

        @raises = signal == :raise
      end

      def request(&)
        counted = Failsafe.attempt { enter_scope }
        watched(&)
      ensure
        Failsafe.attempt { leave_scope } if counted
      end

      def tree_began(state)
        request = current
        opened(request, state) unless request.owner
      end

      def tree_ended(state, error)
        request = current
        request.raised = true if error
        finish(request) if request.owner.equal?(state)
      end

      def failed
        request = current
        request.failed = true if request.owner
      end

      def reported(kept_already)
        @telling.told
        failed
        @telling.outside unless kept_already || open?
      end

      def unplaced = @telling.unplaced

      def keep_alive(object, error) = current.keep(object, error)

      def alive = current.unwound&.objects.to_a

      def open?
        !current.owner.nil?
      end

      private

      def unknown(signal)
        "error_signal must be one of #{SIGNALS.map(&:inspect).join(", ")}, not #{signal.inspect}"
      end

      def watched
        # rubocop:disable Style/SpecialGlobalVars -- host program: $ERROR_INFO needs English, which is not loaded into it
        handled = $!
        # rubocop:enable Style/SpecialGlobalVars
        yield
      ensure
        Failsafe.attempt { raised } if Recorder.raised_since(handled)
      end

      def raised
        current.raised = true
      end

      def current
        request = Thread.current.thread_variable_get(KEY)
        return request if request && request.hold.equal?(self)

        Thread.current.thread_variable_set(KEY, Request.new(self, nil, 0))
      end

      def enter_scope
        request = current
        opened(request, SCOPE) unless request.owner
        request.open += 1 if request.owner.equal?(SCOPE)
      end

      def opened(request, owner)
        (request.raises ||= Raises.new(request)).listen
        request.owner = owner
      end

      def leave_scope
        request = current
        request.open -= 1
        finish(request) if request.open.zero?
      end

      def finish(request)
        failed = failed?(request)
        request.raises.stop
        request.owner = request.unwound = nil
        request.failed = request.raised = false
        failed ? keep : @logger.discard_held
      end

      def failed?(request)
        failed = request.failed || (@raises && request.raised)
        @telling.untold if request.raised && !failed
        failed
      end

      def keep
        @kept += 1 if @logger.keep_held
      end
    end
  end
end
