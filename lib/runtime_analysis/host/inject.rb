# frozen_string_literal: true

module RuntimeAnalysis
  module Host
    module Inject
      CODE = %w[app lib].freeze
      LIB = File.expand_path("../..", __dir__)
      FRAMEWORKS = { "rspec" => -> { defined?(RSpec.configure) },
                     "minitest" => -> { defined?(Minitest) && Minitest.const_defined?(:Test) } }.freeze

      module_function

      def arm(env)
        root = env["RUNTIME_ANALYSIS_ROOT"] or return
        roots = [root, File.realpath(root)].uniq
        finish_last_at_exit
        watch = TracePoint.new(:class) { |opened| watch.disable if settled?(roots, env, opened.path) }
        watch.enable
      end

      def finish_last_at_exit
        at_exit { @recorder&.finish! }
      end

      def settled?(roots, env, path)
        @recorder ||= (record(roots, env) if ours?(roots, path))
        @recorder && tests_named?
      rescue StandardError, ScriptError => e
        warn "ra: the recorder did not start as it should: #{e} (#{e.class})"
        true
      end

      def ours?(roots, path)
        roots.any? { |root| path.start_with?("#{root}/") && !path.start_with?("#{root}/vendor/") }
      end

      def record(roots, env)
        $LOAD_PATH.push(LIB) unless $LOAD_PATH.include?(LIB)
        require "#{LIB}/runtime_analysis"
        RuntimeAnalysis.configure { |config| settings(config, roots, env) }
        RuntimeAnalysis.start!
        RuntimeAnalysis
      end

      def tests_named?
        @tests_named ||= FRAMEWORKS.any? { |file, loaded| loaded.call && name_with(file) }
      end

      def name_with(file)
        require_relative "../#{file}"
        true
      end

      def settings(config, roots, env)
        config.included = code(roots)
        config.recording_dir = output(roots.first, env)
        capture(config, env)
        describe(config, env)
      end

      def capture(config, env)
        config.tier = env.fetch("RUNTIME_ANALYSIS_TIER", "raises")
        config.adaptive = asked?(env, "RUNTIME_ANALYSIS_ADAPTIVE")
        config.mechanism = env["RUNTIME_ANALYSIS_MECHANISM"]&.to_sym
        config.record_ivars = asked?(env, "RUNTIME_ANALYSIS_IVARS")
      end

      def asked?(env, name) = !env[name].to_s.empty?

      def describe(config, env)
        config.label = env["RUNTIME_ANALYSIS_LABEL"]
        config.environment = rails_environment
      end

      def rails_environment
        Rails.env.to_str if defined?(Rails.env)
      end

      def code(roots)
        roots.product(CODE).map { |root, dir| File.join(root, dir) }
      end

      def output(root, env)
        env.fetch("RUNTIME_ANALYSIS_OUTPUT") { File.join(root, "tmp/runtime_analysis") }
      end

      arm(ENV)
    end
  end
end
