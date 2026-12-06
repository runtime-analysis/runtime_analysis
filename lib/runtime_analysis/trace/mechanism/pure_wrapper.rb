# frozen_string_literal: true

require_relative "ruby_wrapper"

module RuntimeAnalysis
  module Trace
    module Mechanism
      class PureWrapper < RubyWrapper
        TEMPLATE = <<~RUBY.freeze
          def %<name>s(%<params>s)
            #{DISPLACED_CHECK}
            Trace.record_spread(%<id>d, self%<passes>s) { super }
          end
        RUBY

        BLOCK_TEMPLATE = <<~RUBY
          define_method(%<name>p) do |*__args, **__kwargs, &__block|
            __beneath = DISPLACED[%<id>d]
            next Trace.call_displaced([%<id>d, __beneath], self, *__args, **__kwargs, &__block) if __beneath

            Trace.record(%<id>d, self, __args, __kwargs) { super(*__args, **__kwargs, &__block) }
          end
        RUBY

        def needs_extension? = false

        private

        def define_captured(mod, name, id, method, tier) = define_generated(mod, name, id, method, tier)

        def source(name, id, method, tier)
          format(TEMPLATE, name: name, id: id, **WrapperShape.for(name, method.parameters, tier: tier).to_h)
        end

        def by_block(name, id)
          format(BLOCK_TEMPLATE, name: name, id: id)
        end
      end
    end
  end
end
