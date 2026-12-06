# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"
require "runtime_analysis/query/nodes"
require_relative "value"

module RuntimeAnalysis
  module Query
    module Index
      class Static
        module Values
          LITERALS = RubyParsing.by_kind(
            symbol_node: "Symbol", string_node: "String", interpolated_string_node: "String",
            integer_node: "Integer", float_node: "Float", nil_node: "NilClass",
            true_node: "TrueClass", false_node: "FalseClass", hash_node: "Hash",
            keyword_hash_node: "Hash", regular_expression_node: "Regexp", range_node: "Range",
            array_node: "Array"
          )

          DOUBLES = %i[instance_double class_double object_double].freeze
          UNKNOWN = "unknown"

          module_function

          def unknown?(klass) = klass == UNKNOWN

          def classify(node, lets)
            Value.new(klass: klass_of(node, lets), elements: elements_of(node, lets), source: node.slice)
          end

          def klass_of(node, lets)
            LITERALS[RubyParsing.kind(node)] || constructed(node) || double_class(node) || bound(node, lets) || UNKNOWN
          end

          def constructed(node)
            return unless RubyParsing.call?(node) && node.name == :new

            RubyParsing.full_name(node.receiver)
          end

          def double_class(node)
            return unless RubyParsing.bare_call?(node, DOUBLES)

            first = Nodes.first_argument(node)
            RubyParsing.constant?(first) ? RubyParsing.full_name(first) : Nodes.symbol_or_string(first)
          end

          def bound(node, lets)
            lets[local_name(node)]
          end

          def local_name(node)
            return node.name if RubyParsing.kind(node) == :local_variable_read_node

            bare_name(node) if RubyParsing.call?(node)
          end

          def bare_name(call)
            call.name if call.receiver.nil? && call.arguments.nil? && call.block.nil?
          end

          def elements_of(node, lets)
            return [] unless RubyParsing.array?(node)

            node.elements.map { |element| klass_of(element, lets) }.uniq
          end
        end
      end
    end
  end
end
