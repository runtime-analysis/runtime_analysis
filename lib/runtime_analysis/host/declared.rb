# frozen_string_literal: true

require "json"

module RuntimeAnalysis
  module Host
    module Declared
      FRAMEWORKS = { jobs: %w[ActiveJob::Base Sidekiq::Job Sidekiq::Worker].freeze,
                     mailers: %w[ActionMailer::Base].freeze,
                     channels: %w[ActionCable::Channel::Base].freeze }.freeze
      LOADED_WHEN_NEEDED = %w[app/jobs app/mailers app/channels].freeze
      UNLISTABLE = [StandardError, ScriptError].freeze

      module_function

      def write(config, app, pid: Process.pid)
        dir = config.recording_dir
        return unless File.exist?(File.join(dir, format("run.%d.json", pid)))

        File.write(File.join(dir, format("declared.%d.json", pid)), JSON.generate(of(app, config.inclusion)))
      end

      def write_at_exit(app)
        at_exit { Failsafe.attempt { write(RuntimeAnalysis.configuration, app) } }
      end

      def of(app, inclusion)
        listed { load_classes(app) }
        present = kinds(app, Own.new(inclusion)).reject { |kind, _list| absent?(kind) }
        present.transform_values { |list| listed(&list) }.compact
      end

      def absent?(kind)
        FRAMEWORKS.key?(kind) && FRAMEWORKS.fetch(kind).none? { |name| const_defined?(name) }
      end

      def kinds(app, own)
        { routes: -> { routes(app) }, jobs: -> { jobs(own) }, mailers: -> { actions(:mailers, own) },
          channels: -> { actions(:channels, own) }, hooks: -> { Hooks.new(own).to_a } }
      end

      def listed
        yield
      rescue *UNLISTABLE
        nil
      end

      def load_classes(app)
        return if app.config.eager_load

        loader = app.autoloaders.main
        loaded_when_needed(app.root).each { |dir| loader.eager_load_dir(dir.to_s) }
      end

      def loaded_when_needed(root)
        LOADED_WHEN_NEEDED.map { |dir| root.join(dir) }.select(&:directory?)
      end

      def routes(app)
        app.reload_routes_unless_loaded if app.respond_to?(:reload_routes_unless_loaded)
        app.routes.routes.filter_map { |route| reached(route) unless route.internal }
      end

      def reached(route)
        controller, action = route.defaults.values_at(:controller, :action)
        return unless controller && action

        [route.verb, route.path.spec.to_s.delete_suffix("(.:format)"), "#{controller}##{action}"]
      end

      def jobs(own)
        entry_points(:jobs, own) { |job| "#{job.name}#perform" if defines?(job, :perform) }
      end

      def actions(kind, own)
        entry_points(kind, own) { |klass| klass.action_methods.map { |action| "#{klass.name}##{action}" } }
      end

      def entry_points(kind, own, &)
        own.under(FRAMEWORKS.fetch(kind)).flat_map(&).compact.sort
      end

      def defines?(mod, name)
        mod.method_defined?(name, false) || mod.private_method_defined?(name, false)
      end

      class Own
        def initialize(inclusion)
          @inclusion = inclusion
        end

        def include?(mod)
          not_since_reloaded?(mod) && @inclusion.include?(Object.const_source_location(mod.name)&.first)
        end

        def classes
          @classes ||= below(Object).select { |klass| include?(klass) }
        end

        def under(names)
          bases = defined_among(names)
          classes.select { |klass| bases.any? { |base| klass < base } }
        end

        private

        def defined_among(names)
          names.select { |name| Object.const_defined?(name) }.map { |name| Object.const_get(name) }
        end

        def below(klass)
          klass.subclasses.flat_map { |subclass| [subclass, *below(subclass)] }
        end

        def not_since_reloaded?(mod)
          Object.const_get(String(mod.name)).equal?(mod)
        rescue NameError
          false
        end
      end

      class Hooks
        def initialize(own)
          @own = own
        end

        def to_a
          @own.classes.flat_map { |klass| of(klass) }.sort
        end

        private

        def of(klass)
          own = klass.instance_methods(false) + klass.private_instance_methods(false) - [:initialize]
          own.filter_map { |name| hook(klass, name, overridden(klass, name)) }
        end

        def hook(klass, name, owner)
          ["#{klass.name}##{name}", "#{owner.name}##{name}"] if owner
        end

        def overridden(klass, name)
          klass.ancestors.find { |ancestor| outside?(ancestor) && Declared.defines?(ancestor, name) }
        end

        def outside?(mod)
          mod.name && !@own.include?(mod)
        end
      end
    end
  end
end
