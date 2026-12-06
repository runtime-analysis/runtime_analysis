# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"
require_relative "seen"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        class Observed
          Parameter = Struct.new(:name, :kind, :type)
          KINDS = { required: :requireds, optional: :optionals, rest: :rest, post: :posts, keyword: :keywords,
                    keyrest: :keyword_rest, block: :block }.freeze
          FORWARDED = %i[rest keyrest block].freeze

          attr_reader :method

          def initialize(method, definition, graph, shapes, seen = Seen)
            @method = method
            @definition = definition
            @graph = graph
            @shapes = shapes
            @seen = seen
          end

          def seen?
            @graph.nodes_of(@method.identity).any?
          end

          def named?
            parameters.all?(&:name)
          end

          def initializer?
            @method.name == "initialize" && !@method.class_method
          end

          def result
            @seen.type(@shapes.return_shape(@method.identity))
          end

          def parameters
            @parameters ||= @definition ? declared : made
          end

          def yields?
            @definition ? yield_in?(@definition.body) : false
          end

          private

          def declared
            list = @definition.parameters or return []
            KINDS.flat_map { |kind, part| Array(list.public_send(part)).flat_map { |node| read(kind, node) } }
          end

          def made
            @method.name.end_with?("=") ? [Parameter.new(:value, :required, argument(0))] : []
          end

          def read(kind, node)
            case RubyParsing.kind(node)
            when :forwarding_parameter_node then FORWARDED.map { |each| Parameter.new(nil, each) }
            when :no_keywords_parameter_node then []
            else named(kind, node)
            end
          end

          def named(kind, node)
            kind = :optional_keyword if RubyParsing.kind(node) == :optional_keyword_parameter_node
            Parameter.new((node.name if node.respond_to?(:name)), kind, type(kind, node))
          end

          def type(kind, node)
            return keyword(node) if kind.end_with?("keyword")

            position = positional.index(node)
            position && argument(position)
          end

          def positional
            [*@definition.parameters.requireds, *@definition.parameters.optionals]
          end

          def keyword(node)
            @seen.type(@shapes.kwarg_shape(@method.identity, node.name.to_s))
          end

          def argument(position)
            @seen.type(@shapes.argument_shape(@method.identity, position))
          end

          def yield_in?(node)
            return false if node.nil? || RubyParsing.definition?(node)

            RubyParsing.kind(node) == :yield_node || node.compact_child_nodes.any? { |child| yield_in?(child) }
          end
        end
      end
    end
  end
end
