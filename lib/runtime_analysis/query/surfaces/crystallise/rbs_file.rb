# frozen_string_literal: true

# no-unit-test: asserted through ../crystallise_spec.rb, which writes and rewrites RBS files.

require "fileutils"
require "runtime_analysis/ruby_parsing"
require_relative "rbs_member"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        class RbsFile
          HEADER = "# Written by `ra crystallise` from recorded runs.\n"
          NOUN = "method"

          def initialize(subject)
            @subject = subject
          end

          def noun = NOUN

          def count
            lines.count { |line| line.match?(/\A\s+(private )?def /) }
          end

          def preview
            HEADER + lines.map { |line| "#{line}\n" }.join
          end

          def target
            File.join("sig", @subject.file.delete_suffix(".rb").concat(".rbs"))
          end

          def save(root)
            path = File.join(root, target)
            ours?(path) && write(path)
          end

          private

          def ours?(path)
            !File.exist?(path) || File.read(path).start_with?(HEADER)
          end

          def write(path)
            FileUtils.mkdir_p(File.dirname(path))
            File.write(path, preview)
          end

          def lines
            @lines ||= spaced(@subject.outline.scopes.map { |scope| block(scope, 0) })
          end

          def block(scope, depth)
            inside = spaced([members(scope, depth + 1), *nested(scope).map { |inner| block(inner, depth + 1) }])
            inside.empty? ? [] : framed(scope.node, inside, "  " * depth)
          end

          def framed(node, inside, indent)
            ["#{indent}#{header(node)}", *inside, "#{indent}end"]
          end

          def spaced(parts)
            parts.reject(&:empty?).flat_map { |part| ["", *part] }.drop(1)
          end

          def nested(scope)
            scope.scopes.select(&:namespace?)
          end

          def members(scope, depth)
            methods = bodies(scope).flat_map { |body| @subject.seen_in(body) }
            methods.map { |method| "#{"  " * depth}#{member(method, @subject.lexical(scope))}" }
          end

          def bodies(scope)
            [scope, *scope.scopes.reject(&:namespace?).flat_map { |inner| bodies(inner) }]
          end

          def member(method, lexical)
            RbsMember.new(@subject.observed(method), lexical)
          end

          def header(node)
            case RubyParsing.kind(node)
            when :constant_write_node then "class #{node.name}"
            when :module_node then "module #{node.constant_path.slice}"
            else "class #{node.constant_path.slice}#{above(node)}"
            end
          end

          def above(node)
            " < #{node.superclass.slice}" if RubyParsing.constant?(node.superclass)
          end
        end
      end
    end
  end
end
