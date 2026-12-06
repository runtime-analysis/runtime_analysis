# frozen_string_literal: true

require "runtime_analysis/native"
require_relative "inclusion"
require_relative "installer"
require_relative "configuration/tier"
require_relative "configuration/capturing"
require_relative "configuration/per_run"

module RuntimeAnalysis
  module Trace
    class Configuration
      DEFAULT_RECORDING_DIR = "./tmp/runtime_analysis"

      attr_accessor :included, :excluded, :excluded_files, :recording_dir, :retain, :adaptive, :errors_only,
                    :environment, :nil_index, :revision, :record_ivars
      attr_writer :rotate, :error_signal, :mechanism, :class_builders

      include Capturing
      include PerRun

      def self.tier(name) = Tier.number(name)

      def rotate
        @rotate || {}
      end

      def tier
        @tier || (errors_only ? ERRORS_ONLY_TIER : 1)
      end

      def tier=(value)
        @tier = Tier.number(value)
      end

      def error_signal
        @error_signal || :raise
      end

      def ring
        @ring || RING
      end

      def ring=(size)
        bytes = Native.bytes(size)
        raise ArgumentError, format(RING_REFUSAL, size.inspect) unless bytes.nil? || RING_SIZES.cover?(bytes)

        @ring = bytes
      end

      RING = 8 * 1024 * 1024
      RING_SIZES = ((64 * 1024)..(1024**3))
      RING_REFUSAL = "ring must be between 64KB and 1GB for each recording thread, not %s"

      ERRORS_ONLY_TIER = Tier.number(:raises)
      ERRORS_ONLY_REFUSALS = {
        pure: "errors_only holds a request in the native sink, and mechanism :pure records without it",
        tier: "errors_only keeps a failed request to say what it raised and where its nil came from, " \
              "which takes tier :raises",
        adaptive: "errors_only cannot be on with adaptive yet: adaptive mode skips the calls a request " \
                  "repeats, and a failed request would be written without them"
      }.freeze

      def check!
        refusal = errors_only_refusal
        raise ArgumentError, ERRORS_ONLY_REFUSALS.fetch(refusal) if refusal
      end

      def mechanism
        @mechanism || (RUBY_ENGINE == "ruby" ? :native : :pure)
      end

      def initialize
        @included = Inclusion.default_directories
        @excluded = []
        @excluded_files = []
        @recording_dir = DEFAULT_RECORDING_DIR
      end

      def include_gems(*names, depth: 1)
        names.each { |name| gems[name.to_s] = depth }
      end

      def gems
        @gems ||= {}
      end

      def class_builders
        @class_builders ||= Installer.default_builders
      end

      def inclusion
        Inclusion.new(included: included, excluded: excluded, excluded_files: excluded_files,
                      gems: gem_directories)
      end

      private

      def errors_only_refusal
        return unless errors_only
        return :pure if mechanism == :pure
        return :tier if tier < ERRORS_ONLY_TIER

        :adaptive if adaptive
      end

      def gem_directories
        gems.to_h do |name, depth|
          spec = Gem.loaded_specs[name] or raise ArgumentError, "include_gems: #{name} is not in the bundle"
          [spec.full_gem_path, depth]
        end
      end
    end
  end
end
