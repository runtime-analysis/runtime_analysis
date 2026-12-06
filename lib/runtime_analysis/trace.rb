# frozen_string_literal: true

require_relative "native"
require_relative "trace/state"
require_relative "trace/inclusion"
require_relative "trace/recorder"
require_relative "trace/mechanism"
require_relative "trace/installer"
require_relative "trace/novelty"
require_relative "trace/hold"
require_relative "trace/entries"
require_relative "trace/nil_origin"
require_relative "trace/configuration"

module RuntimeAnalysis
  module Trace
    NATIVE_OFFSET = 2

    Capture = Struct.new(:tier, :novelty, :mechanism, :builders, :hold, :probe, :seen, :ivars, keyword_init: true)

    class Capture
      def initialize(tier: Configuration.tier(:calls), mechanism: :native, seen: Recording.unreported, **rest)
        super
      end
    end

    class << self
      include(*Mechanism.entries)
      include Installer.body_sync
      include Hold.requests
      include Entries

      def start(logger:, inclusion:, capture: Capture.new, registry: Installer.registry_after(@registry), called: nil)
        @registry = registry
        @recorder = Recorder.new(registry:, inclusion:, logger:, capture:)
        @installer = Installer.new(registry: registry, inclusion: inclusion, called: called, capture: capture,
                                   wrapper: Mechanism.wrapper(capture.mechanism, tier: capture.tier))
        activate(capture.tier, capture.builders)
      end

      def start_configured(configuration, logger)
        inclusion = configuration.inclusion
        start(logger: logger, inclusion: inclusion, called: configuration.called_names(inclusion),
              capture: configuration.capture(logger))
        sweep
      end

      def sweep
        @installer&.sweep
      end

      def stop
        @enabled = false
        stop_wrapper
        @visibility_sync&.disable
      end

      def enabled?
        @enabled == true
      end

      attr_reader :registry

      def seen = @recorder.seen

      def configuration = Configuration.new

      def raised_since(handled) = Recorder.raised_since(handled)

      def on_defined(mod, name, class_method:)
        @installer.on_defined(mod, name, class_method: class_method)
      end

      def on_removed(mod, name, class_method:)
        @installer.on_removed(mod, name, class_method: class_method)
      end

      def visibility_changed(mod)
        @installer.resync(mod)
      end

      def wrapped_original(method)
        return nil unless wraps?(method.owner)

        @installer.own_beneath(method) || @installer.last_original(method.owner, method.name)
      end

      def never_wrapped = @installer.never_wrapped

      def wraps?(mod) = !@installer.nil? && @installer.wraps?(mod)

      def unwrapped(bodies)
        Failsafe.attempt(bodies) { bodies.map { |body| (wrapped_original(body) if method_object?(body)) || body } }
      end

      def method_object?(object)
        # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
        Method === object || UnboundMethod === object
        # rubocop:enable Style/CaseEquality
      end

      def pause_discovery
        @installer&.pause
      end

      def resume_discovery
        @installer&.resume
      end

      def stats
        info = { running: enabled? }
        info.merge!(Native.stats) if Native.loaded?
        info.merge!(@recorder.stats) if @recorder
        info.merge(Failsafe.stats)
      end

      def record_before_native(id, receiver, args, kwargs, depth = NATIVE_OFFSET)
        return nil unless enabled?

        @recorder.before(id, receiver, args, kwargs, depth)
      end

      def record_finish(token, error, result)
        @recorder.finish(token, error, result)
      end

      def record_exit
        @recorder.exit_tree
      end

      private

      def activate(tier, builders)
        Installer.watch_builders(builders, @installer)
        @installer.install
        visibility_sync.enable
        @enabled = true
        start_wrapper(tier)
      end
    end
  end
end
