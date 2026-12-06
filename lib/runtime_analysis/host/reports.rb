# frozen_string_literal: true

require_relative "../failsafe"

module RuntimeAnalysis
  module Host
    module Reports
      RECENT = 64

      @weakly_remembered = ObjectSpace::WeakMap.new
      @held_strongly = Queue.new

      module_function

      def reported(error)
        # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
        return unless Exception === error
        # rubocop:enable Style/CaseEquality

        origin = Failsafe.attempt { kept(error) }
        Failsafe.host { yield origin } if origin && block_given?
        nil
      end

      def remembering
        # rubocop:disable Style/SpecialGlobalVars -- host program: $ERROR_INFO needs English, which is not loaded into it
        handled = $!
        # rubocop:enable Style/SpecialGlobalVars
        yield
      ensure
        error = Trace.raised_since(handled)
        # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
        remember(error) if StandardError === error || ScriptError === error
        # rubocop:enable Style/CaseEquality
      end

      def remember(error)
        RuntimeAnalysis.keep_request
        @weakly_remembered[error] = held_strongly(RuntimeAnalysis.nil_origin(error))
      end

      def held_strongly(origin)
        @held_strongly << origin
        @held_strongly.deq if @held_strongly.size > RECENT
        origin
      end

      def kept(error)
        Trace.reported(@weakly_remembered.key?(error))
        RuntimeAnalysis.nil_origin(error) || @weakly_remembered[error]
      end
    end
  end
end
