# frozen_string_literal: true

require_relative "installer/registry"
require_relative "installer/probe"
require_relative "inclusion"
require_relative "installer/alias_repair"
require_relative "installer/reflection"
require_relative "installer/hook"
require_relative "installer/deferral"
require_relative "installer/included_gems"
require_relative "installer/built_classes"
require_relative "installer/wrapping"
require_relative "installer/sorbet"
require_relative "installer/answers"

module RuntimeAnalysis
  module Trace
    class Installer
      NEVER_WRAPPED = [::BasicObject, ::Object, ::Kernel, ::Module, ::Class].freeze

      autoload :CalledNames, File.join(__dir__, "installer/called_names")

      include AliasRepair
      include Deferral
      include IncludedGems
      include Hook.unheard
      include BuiltClasses
      include Wrapping
      extend Answers

      def self.copying
        was = copying?
        Thread.current[:runtime_analysis_copying] = true
        yield
      ensure
        Thread.current[:runtime_analysis_copying] = was || false
      end

      def self.copying? = Thread.current[:runtime_analysis_copying]

      def initialize(registry:, inclusion:, wrapper:, called: nil, capture: Capture.new)
        @registry = registry
        @inclusion = inclusion
        @wrapper = wrapper
        init_tracking(called, capture)
        init_deferral
      end

      def install
        Native.require! if @wrapper.needs_extension?
        Module.prepend(Hook)
        Reflection.install
        Sorbet.install
      end

      def wraps?(mod) = @wrapper.own?(mod)

      def last_original(wrapper_module, name)
        @remembered.fetch([@wrapper.target_of(wrapper_module), name])
      end

      def own_beneath(wrapper_method)
        beneath = wrapper_method.super_method
        beneath if beneath && beneath.owner == @wrapper.target_of(wrapper_method.owner)
      end

      def on_defined(mod, name, class_method:)
        target = class_method ? mod.singleton_class : mod
        return if untouchable?(mod, target)

        Failsafe.attempt { @paused ? enqueue(target, name, class_method) : discover(target, name, class_method) }
      end

      def untouchable?(mod, target)
        self.class.copying? || NEVER_WRAPPED.include?(mod) || !keyable?(target) || one_object?(target)
      end

      def on_removed(mod, name, class_method:)
        key = [class_method ? mod.singleton_class : mod, name]
        return unless ask_host(false) { @wrapped.include?(key) }

        Failsafe.attempt { forget(*key) }
      end

      def resync(mod)
        [mod, mod.singleton_class].each do |target|
          Failsafe.attempt { @wrapper.resync_visibility(target) } if ask_host(false) { @wrapper.wrapped?(target) }
        end
      end

      private

      def ask_host(otherwise)
        yield
      rescue StandardError
        otherwise
      end

      def keyable?(target) = ask_host(false) { target.hash }

      def forget(target, name)
        @wrapped.delete([target, name])
        @originals.delete([target, name])
        @wrapper.unwrap(target, name, beneath: @remembered.fetch([target, name]))
      end

      def init_tracking(called, capture)
        @called = called
        watch(capture)
        @wrapped = Set.new
        @originals = {}
        @remembered = {}
      end

      def discover(target, name, class_method)
        restore_displaced(target, name)
        method = original(target, name)
        return if settled?(target, name, method)

        reach = reach_of(name, location_of(target, name, method)&.first)
        reach ? wrap_traced(target, name, class_method, method, reach) : redefined(target, name, method)
      end

      def redefined(target, name, method)
        remember(target, name, method) if @originals.key?([target, name])
      end

      def remember(target, name, method)
        @originals[[target, name]] = @remembered[[target, name]] = method
      end

      def original(target, name)
        Enumerator.produce(defined_on(target, name), &:super_method).find { |method| !wrapper?(method) }
      end

      def wrapper?(method)
        method && @wrapper.own?(method.owner)
      end

      def defined_on(target, name)
        raw_method(target, name)
      rescue NameError
        nil
      end

      def raw_method(mod, name) = Reflection.raw_instance_method(mod, name)
    end
  end
end
