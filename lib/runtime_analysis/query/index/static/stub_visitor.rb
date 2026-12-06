# frozen_string_literal: true

# no-unit-test: asserted through ../static_spec.rb, whose #stubs examples drive it.

require "runtime_analysis/ruby_parsing"
require_relative "stub"
require "runtime_analysis/query/nodes"
require_relative "values"

module RuntimeAnalysis
  module Query
    module Index
      class Static
        class StubVisitor < RubyParsing.visitor
          GROUPS = %i[describe context feature shared_examples shared_context].freeze
          EXAMPLES = %i[it specify example scenario].freeze
          LETS = %i[let let!].freeze
          STUB_KINDS = { allow: :allow_receive, expect: :expect_receive, allow_any_instance_of: :allow_any_instance,
                         expect_any_instance_of: :expect_any_instance }.freeze
          STUBBERS = STUB_KINDS.keys.freeze
          DOUBLE_KINDS = { instance_double: :instance_double, class_double: :class_double,
                           object_double: :instance_double, double: :double }.freeze

          attr_reader :stubs

          def initialize(file)
            super()
            @file = file
            @stubs = []
            @descriptions = []
            @lets = {}
          end

          def visit_call_node(node)
            return within_group(node) { super } if group?(node)
            return within_example(node) { super } if example?(node)

            record(node)
            super
          end

          private

          def record(node)
            record_let(node) if RubyParsing.bare_call?(node, LETS)
            record_expectation(node) if expectation?(node)
            record_double(node) if RubyParsing.bare_call?(node, DOUBLE_KINDS)
          end

          def group?(node)
            GROUPS.include?(node.name) && node.block
          end

          def example?(node)
            EXAMPLES.include?(node.name) && node.block
          end

          def expectation?(node)
            node.name == :to && RubyParsing.bare_call?(node.receiver, STUBBERS)
          end

          def within_group(node)
            @descriptions << description(node)
            yield
            @descriptions.pop
          end

          def within_example(node, &)
            @example = "#{@file}:#{node.start_line}"
            within_group(node, &)
            @example = nil
          end

          def description(node)
            first = Nodes.first_argument(node)
            Nodes.symbol_or_string(first) || first&.slice
          end

          def record_let(node)
            name = Nodes.symbol_or_string(Nodes.first_argument(node))
            value = Nodes.block_value(node)
            return unless name

            klass = Values.klass_of(value, @lets)
            @lets[name.to_sym] = klass unless Values.unknown?(klass)
          end

          def record_expectation(node)
            target = Nodes.first_argument(node.receiver)
            kind = STUB_KINDS.fetch(node.receiver.name)
            messages(Nodes.first_argument(node)).each { |message, returns| add(kind, target, message, returns, node) }
          end

          def messages(matcher)
            chain = Nodes.call_chain(matcher)
            receive = chain.find { |call| call.name == :receive }
            return received(receive, chain) if receive

            chain.select { |call| call.name == :receive_messages }
                 .flat_map { |call| Nodes.pairs(Nodes.first_argument(call)) }
          end

          def received(receive, chain)
            and_return = chain.find { |call| call.name == :and_return }
            returns = and_return ? Nodes.first_argument(and_return) : Nodes.block_value(receive)
            [[Nodes.symbol_or_string(Nodes.first_argument(receive)), returns]]
          end

          def record_double(node)
            kind = DOUBLE_KINDS.fetch(node.name)
            messages = Nodes.pairs(Nodes.arguments(node).last)
            add(kind, node, nil, nil, node) if messages.empty?
            messages.each { |message, value| add(kind, node, message, value, node) }
          end

          def add(kind, target, message, returns, node)
            @stubs << Stub.new(kind: kind, klass: klass_for(target), receiver: target&.slice, message: message,
                               returns: returns && Values.classify(returns, @lets), file: @file,
                               line: node.start_line, example_location: @example,
                               description: @descriptions.compact.join(" "))
          end

          def klass_for(target)
            return RubyParsing.full_name(target) if RubyParsing.constant?(target)

            klass = Values.klass_of(target, @lets)
            klass unless Values.unknown?(klass)
          end
        end
      end
    end
  end
end
