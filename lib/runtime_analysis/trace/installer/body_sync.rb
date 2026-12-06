# frozen_string_literal: true

# no-unit-test: asserted through trace_spec.rb, whose examples declare visibility after a def and
# define singleton methods, and installer_spec.rb for the sweep itself.

module RuntimeAnalysis
  module Trace
    class Installer
      module BodySync
        private

        def visibility_sync
          @visibility_sync ||= TracePoint.new(:end) { |tp| @installer.body_closed(tp.self) }
        rescue ArgumentError
          @visibility_sync = NoTracePoint
        end

        module NoTracePoint
          def self.enable; end
          def self.disable; end
        end
      end
    end
  end
end
