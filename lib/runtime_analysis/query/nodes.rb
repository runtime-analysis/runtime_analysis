# frozen_string_literal: true

# no-unit-test: asserted through index/static_spec.rb, which reads classes built by Struct.new and class_methods blocks.

require "runtime_analysis/ruby_parsing"

module RuntimeAnalysis
  module Query
    module Nodes
      BUILDERS = %i[new define].freeze

      module_function

      def class_block?(node)
        built = node.value
        RubyParsing.call?(built) && BUILDERS.include?(built.name) && RubyParsing.block?(built.block)
      end

      def arguments(node)
        node.arguments ? node.arguments.arguments : []
      end

      def first_argument(node)
        arguments(node).first
      end

      def block_value(node)
        block = node.block
        return unless RubyParsing.block?(block) && RubyParsing.statements?(block.body)

        block.body.body.last
      end

      def class_methods_block?(node)
        RubyParsing.bare_call?(node, [:class_methods]) && !node.block.nil?
      end

      def symbol_or_string(node)
        node.unescaped if RubyParsing.symbol?(node) || RubyParsing.kind(node) == :string_node
      end

      def pairs(node)
        return [] unless node.respond_to?(:elements)

        node.elements.filter_map { |assoc| pair(assoc) if RubyParsing.pair?(assoc) }
      end

      def pair(assoc)
        key = symbol_or_string(assoc.key)
        [key, assoc.value] if key
      end

      def call_chain(node)
        return [] unless RubyParsing.call?(node)

        [node, *call_chain(node.receiver)]
      end
    end
  end
end
