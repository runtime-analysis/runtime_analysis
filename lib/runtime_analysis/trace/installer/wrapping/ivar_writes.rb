# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"

module RuntimeAnalysis
  module Trace
    class Installer
      module Wrapping
        class IvarWrites
          RETURNING = RubyParsing.kinds(:instance_variable_write_node, :instance_variable_operator_write_node,
                                        :instance_variable_or_write_node, :instance_variable_and_write_node)
          WRITES = RubyParsing.kinds(*RETURNING, :instance_variable_target_node)

          def initialize
            @defs = {}
          end

          def of(file, line)
            return [] unless file && File.file?(file) && RubyParsing.available?

            defs_in(file).fetch(line, [])
          end

          private

          def defs_in(file)
            @defs[file] ||= Failsafe.attempt({}) { by_line(RubyParsing.tree_of_file(file)) }
          end

          def by_line(tree, found = {})
            tree.compact_child_nodes.each do |node|
              found[node.location.start_line] ||= watched(node) if RubyParsing.definition?(node)
              by_line(node, found)
            end
            found
          end

          def watched(definition)
            writes = own_writes(definition)
            returned = write_the_call_returns(definition)
            writes -= [returned.name] if returned && writes.count(returned.name) == 1
            writes.uniq
          end

          def write_the_call_returns(definition)
            body = definition.body
            last = body.body.last if RubyParsing.statements?(body)
            last if RETURNING.include?(RubyParsing.kind(last))
          end

          def own_writes(node)
            node.compact_child_nodes.flat_map do |child|
              next [] if RubyParsing.definition?(child)

              WRITES.include?(RubyParsing.kind(child)) ? [child.name, *own_writes(child)] : own_writes(child)
            end
          end
        end
      end
    end
  end
end
