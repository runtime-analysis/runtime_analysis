# frozen_string_literal: true

return unless defined?(Rails::Railtie)

require_relative "controller_entry_point"
require_relative "declared"

module RuntimeAnalysis
  module Host
    class Railtie < Rails::Railtie
      initializer "runtime_analysis.reload_pause" do
        next unless defined?(ActiveSupport::Reloader)

        ActiveSupport::Reloader.to_run      { RuntimeAnalysis.pause_discovery }
        ActiveSupport::Reloader.to_complete { RuntimeAnalysis.resume_discovery }
      end

      initializer "runtime_analysis.environment" do
        RuntimeAnalysis.configuration.environment ||= Rails.env.to_s
      end

      initializer "runtime_analysis.requests", after: :load_config_initializers do |app|
        next unless RuntimeAnalysis.configuration.errors_only

        app.config.middleware.insert(0, Middleware, entry_point: false)
        RuntimeAnalysis.finish_at_exit
      end

      initializer "runtime_analysis.declared" do |app|
        Declared.write_at_exit(app) unless Rails.env == "test"
      end

      initializer "runtime_analysis.entry_points" do
        ActiveSupport.on_load(:action_controller) { include ControllerEntryPoint }
      end

      config.after_initialize do
        ActiveSupport.on_load(:active_job) { JobRunners.active_job(self) }
      end
    end
  end
end
