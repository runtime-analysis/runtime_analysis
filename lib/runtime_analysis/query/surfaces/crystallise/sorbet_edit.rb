# frozen_string_literal: true

# no-unit-test: asserted through ../crystallise_spec.rb, which inserts and replaces sigs.

require_relative "sig_text"
require "runtime_analysis/query/nodes"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        class SorbetEdit
          ROOM = 100
          NOUN = "sig"
          Insertion = Struct.new(:index, :text)

          class Insertion
            def outdented
              text.lines.map { |line| line.delete_prefix(text.delete_suffix(text.lstrip)) }
            end
          end

          def initialize(subject)
            @subject = subject
            @lines = subject.text.lines
          end

          def noun = NOUN

          def count
            sigs.size
          end

          def target
            @subject.file
          end

          def preview
            sigs.map { |sig| shown(sig) }.join
          end

          def save(root)
            File.write(File.join(root, target), text)
          end

          def text
            before = (extends + sigs).group_by(&:index)
            @lines.each_with_index.map { |line, index| "#{before.fetch(index, []).map(&:text).join}#{line}" }.join
          end

          private

          def shown(sig)
            above = sig.outdented.map { |line| "  #{line}" }.join
            "#{target}:#{sig.index + 1}\n#{above}  #{@lines.fetch(sig.index).strip}\n"
          end

          def indent(index)
            line = @lines.fetch(index)
            line.delete_suffix(line.lstrip)
          end

          def sigs
            @sigs ||= bodies.flat_map { |scope| signable(scope).map { |method| sig(method, scope) } }
          end

          def bodies
            [].tap { |all| @subject.outline.each { |scope| all << scope if scope.node } }
          end

          def signable(scope)
            @subject.seen_in(scope).select { |method| line_above?(method, scope) && signable?(method) }
          end

          def line_above?(method, scope)
            method.line > scope.node.start_line
          end

          def signable?(method)
            definition = @subject.source.definition(method)
            definition && !@subject.source.signed?(definition) && @subject.observed(method).named?
          end

          def sig(method, scope)
            index = method.line - 1
            Insertion.new(index, sig_lines(method, scope, indent(index)))
          end

          def sig_lines(method, scope, indent)
            text = SigText.new(@subject.observed(method), @subject.lexical(scope))
            text.lines(ROOM - indent.size).map { |line| "#{indent}#{line}\n" }.join
          end

          def extends
            bodies.reject(&:extended).reject { |scope| signable(scope).empty? }.map { |scope| extend_in(scope) }
          end

          def extend_in(scope)
            index = scope.node.start_line
            Insertion.new(index, "#{indent(index - 1)}  extend T::Sig\n#{"\n" if @lines.fetch(index).match?(/\S/)}")
          end
        end
      end
    end
  end
end
