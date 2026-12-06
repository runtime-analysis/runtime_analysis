# frozen_string_literal: true

# no-unit-test: asserted through ../crystallise_spec.rb, which crystallises whole files.

require "runtime_analysis/ruby_parsing"
require "runtime_analysis/query/index"
require_relative "observed"
require_relative "lexical"
require_relative "outline"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        class Subject
          attr_reader :file, :text, :source

          def initialize(file, text, recording, seen)
            @file = file
            @text = text
            @source = Index.source(text)
            @graph, @shapes = recording
            @seen = seen
          end

          def outline
            @outline ||= Outline.of(RubyParsing.tree_of(@text))
          end

          def observed(method)
            @observed ||= {}
            @observed[method] ||= observe(method)
          end

          def observe(method)
            Observed.new(method, @source.definition(method), @graph, @shapes, @seen)
          end

          def seen_in(scope)
            @source.methods.select { |method| scope.lines.include?(method.line) && observed(method).seen? }
          end

          def lexical(scope)
            @known ||= @graph.static.classes.to_set(&:name)
            Lexical.new(scope.nesting, @known)
          end

          def seen?
            @source.methods.any? { |method| observed(method).seen? }
          end
        end
      end
    end
  end
end
