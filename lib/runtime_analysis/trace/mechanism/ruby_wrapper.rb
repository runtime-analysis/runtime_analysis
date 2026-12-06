# frozen_string_literal: true

require_relative "wrapper"
require "runtime_analysis/trace/installer"
require_relative "frame_readers"
require_relative "wrapper_shape"
require "runtime_analysis/trace/state"

module RuntimeAnalysis
  module Trace
    module Mechanism
      class RubyWrapper < Wrapper
        FILE = "(runtime_analysis wrapper)"
        OPERATORS = %i[+ - * / % ** == != < <= > >= <=> << >> & | ^ ~ ! =~ !~ === [] []= +@ -@ ~@ !@].freeze

        ENTRY = Native.wrapper
        CAPTURING_FROM = 3

        # rubocop:disable Style/MutableConstant -- hot path: a constant for each wrapper has YJIT recompile them all
        DISPLACED = {}
        # rubocop:enable Style/MutableConstant
        DISPLACED_CHECK = <<~RUBY.chomp
          unless DISPLACED.empty?
              __beneath = DISPLACED[%<id>d]
              return Trace.call_displaced([%<id>d, __beneath], self, %<forward>s) if __beneath
            end
        RUBY

        PLAIN = <<~RUBY.freeze
          def %<name>s(%<params>s)
            #{DISPLACED_CHECK}
            __ra = ENTRY.enter(%<id>d, self%<passes>s)
            super
          ensure
            ENTRY.leave(__ra) if __ra
          end
        RUBY

        CAPTURING = <<~RUBY.freeze
          def %<name>s(%<params>s)
            #{DISPLACED_CHECK}
            __ra = ENTRY.enter(%<id>d, self%<passes>s)
            __rv = super
            __done = true
            __rv
          rescue ::Exception => __e
            __done = true
            Trace.raised_in(self, __e)
            ENTRY.pass_on(__e)
          ensure
            ENTRY.leave(__ra, __rv, __e, __done) if __ra
          end
        RUBY

        BY_BLOCK = <<~RUBY
          define_method(%<name>p) do |*__args, **__kwargs, &__block|
            __beneath = DISPLACED[%<id>d]
            next Trace.call_displaced([%<id>d, __beneath], self, *__args, **__kwargs, &__block) if __beneath

            __ra = ENTRY.enter(%<id>d, self, *__args, **__kwargs)
            begin
              __rv = super(*__args, **__kwargs, &__block)
              __done = true
              __rv
            rescue ::Exception => __e
              __done = true
              Trace.raised_in(self, __e)
              ENTRY.pass_on(__e)
            ensure
              ENTRY.leave(__ra, __rv, __e, __done) if __ra
            end
          end
        RUBY

        def initialize(tier:, frame_readers: FrameReaders.new)
          super()
          @tier = tier
          @frame_readers = frame_readers
          forget
        end

        private

        def forget
          @native = Set.new
          @ids = {}
          DISPLACED.clear
        end

        def define(mod, name, id, probed)
          tier = probed ? CAPTURING_FROM : @tier
          State.current.capture { define_captured(mod, name, id, method_of(target_of(mod), name), tier) }
        end

        def define_captured(mod, name, id, method, tier)
          reads_caller?(method) ? define_natively(mod, name, id) : define_generated(mod, name, id, method, tier)
        end

        def define_generated(mod, name, id, method, tier)
          @native.delete([mod, name])
          DISPLACED.delete(@ids[[mod, name]])
          define_in_ruby(mod, name, @ids[[mod, name]] = id, method, tier)
        end

        def define_in_ruby(mod, name, id, method, tier)
          discard(mod, name)
          mod.module_eval(definable?(name) ? source(name, id, method, tier) : by_block(name, id), FILE)
        end

        def discard(mod, name)
          mod.remove_method(name) if mod.method_defined?(name) || mod.private_method_defined?(name)
        end

        def define_natively(mod, name, id)
          @native.add([mod, name])
          Wrapper.instance_method(:define).bind_call(self, mod, name, id)
        end

        def drop(mod, name, beneath)
          @native.include?([mod, name]) ? super : DISPLACED[@ids.fetch([mod, name])] = beneath
        end

        def reads_caller?(method)
          file, line = Installer.source_location(method)
          @frame_readers.reads_caller?(file, line)
        end

        def definable?(name) = name.match?(/\A[A-Za-z_][A-Za-z0-9_]*[?!=]?\z/) || OPERATORS.include?(name)

        def method_of(target, name) = Installer.unpatched_method(target, name)

        def source(name, id, method, tier)
          shape = WrapperShape.for(name, method.parameters, tier: tier)
          format(tier >= CAPTURING_FROM ? CAPTURING : PLAIN, name: name, id: id, **shape.to_h)
        end

        def by_block(name, id) = format(BY_BLOCK, name: name, id: id)
      end
    end
  end
end
