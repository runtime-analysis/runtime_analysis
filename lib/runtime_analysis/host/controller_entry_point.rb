# frozen_string_literal: true

# no-unit-test: asserted by railtie_spec.rb, which runs a controller action through the Railtie's hook.

module RuntimeAnalysis
  module Host
    module ControllerEntryPoint
      def self.included(base)
        base.around_action { |controller, action| controller.runtime_analysis_entry_point(&action) }
      end

      def runtime_analysis_entry_point(&)
        identity = "#{request.method} #{request.path} (#{self.class.name}##{action_name})"
        RuntimeAnalysis.with_entry_point_unless_set(identity, &)
      end
    end
  end
end
