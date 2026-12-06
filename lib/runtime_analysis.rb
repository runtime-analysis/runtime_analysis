# frozen_string_literal: true

require_relative "runtime_analysis/version"
require_relative "runtime_analysis/errors"
require_relative "runtime_analysis/platform"
require_relative "runtime_analysis/failsafe"
require_relative "runtime_analysis/recording"
require_relative "runtime_analysis/native"
require_relative "runtime_analysis/trace"
require_relative "runtime_analysis/recording/sink"
require_relative "runtime_analysis/host"

# no-unit-test: entry-point module + public API, covered by lib/runtime_analysis_spec.rb
module RuntimeAnalysis
  class Error < StandardError; end

  Middleware ||= Host.middleware
  Web ||= Host.web

  class << self
    def configure
      yield configuration if block_given?
      configuration
    end

    def configuration
      @configuration ||= Trace.configuration
    end

    def start!
      return if running? || Failsafe.off?

      configuration.check!
      @logger = Recording.open(configuration)
      start_tracing
      @running = true
    end

    def start_tracing
      Host.install_job_runners if configuration.errors_only
      Trace.start_configured(configuration, @logger)
    end

    def follow(framework)
      Host.follow(framework)
    end

    def finish!
      return unless running?

      @running = false
      Failsafe.attempt { close_recording }
    end

    def finish_at_exit
      at_exit { finish! }
    end

    def close_recording
      Trace.stop
      Recording.close(configuration, @logger, Trace.registry.files, Trace.seen)
      Recording.never_wrapped(configuration, Trace.never_wrapped)
    end

    def running?
      @running == true
    end

    def stats
      Trace.stats
    end

    def pause_discovery
      Trace.pause_discovery
    end

    def resume_discovery
      Trace.resume_discovery
    end

    def entry_point
      Trace.entry_point
    end

    def entry_point=(identity)
      Trace.entry_point = identity
    end

    def with_entry_point(identity, &)
      Trace.with_entry_point(identity, &)
    end

    def with_entry_point_unless_set(identity, &)
      entry_point ? with_inner_entry(identity, &) : with_entry_point(identity, &)
    end

    def inner_entry
      Trace.inner_entry
    end

    def with_inner_entry(identity, &)
      Trace.with_inner_entry(identity, &)
    end

    def request(identity = nil, &)
      Trace.request(identity, &)
    end

    def job(identity = nil, &)
      request(identity) { Host.remembering(&) }
    end

    def reported(error, &)
      Host.reported(error, &)
    end

    def keep_request
      Trace.keep_request
    end

    def nil_origin(error)
      Trace.nil_origin(error)
    end
  end
end
