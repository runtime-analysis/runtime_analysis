# frozen_string_literal: true

require_relative "node"
require_relative "tree"
require_relative "values"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        class TreeBuilder
          def initialize
            @trees = {}
            @stacks = {}
          end

          HANDLERS = { Call => :add_call, Return => :add_return, Unwind => :add_unwind, Kwargs => :add_kwargs,
                       Entry => :add_entry, InnerEntry => :add_inner_entry, Value => :add_value,
                       Answered => :add_answered }.freeze

          def trees
            @trees.each_value { |tree| finish(tree) }
            @trees.values
          end

          def <<(row)
            __send__(HANDLERS.fetch(row.class), row)
            self
          end

          private

          def tree_for(uuid)
            @trees[uuid] ||= Tree.new(uuid)
          end

          def stack_for(uuid)
            @stacks[uuid] ||= []
          end

          def node_for(row)
            @trees[row.uuid]&.by_step(row.step)
          end

          def add_call(row)
            push(Node.new(row, row.path ? open_path(row) : open_frame(row)))
          end

          def push(node)
            tree_for(node.call.uuid).add(node)
            stack_for(node.call.uuid).push(node)
          end

          def open_path(row)
            stack = stack_for(row.uuid)
            lineage = row.path.lineage
            stack.slice!(shared_depth(stack, lineage)..)
            infer(row, lineage.drop(stack.size))
            stack.last
          end

          def shared_depth(stack, lineage)
            stack.zip(lineage).take_while { |open, path| path && open.call.path.id == path.id }.size
          end

          def infer(row, missing)
            missing.each_with_index { |path, index| add_inferred(row, path, index.succ.fdiv(missing.size.succ)) }
          end

          def add_inferred(row, path, part_of_gap)
            call = inferred_call(row.uuid, row.step - 1 + part_of_gap, path)
            push(Node.new(call, stack_for(row.uuid).last))
          end

          def inferred_call(uuid, step, path)
            Reading.row(:call, uuid: uuid, step: step, call_file: path.call_file, call_line: path.call_line, path: path,
                               container: path.container(path.call_file, path.call_line), callee: path.callee,
                               tier: 1, args: [], inferred: true)
          end

          def open_frame(row)
            stack = stack_for(row.uuid)
            stack.pop(above(stack) { |open| open.callee.eql?(row.container) })
            stack.last
          end

          def above(stack)
            stack.reverse_each.take_while { |open| !yield(open) }.size
          end

          def add_return(row)
            close(row) { |node| node.return = row }
          end

          def add_unwind(row)
            close(row) { |node| node.unwind = row }
          end

          def add_kwargs(row)
            node_for(row)&.kwargs = row
          end

          def add_answered(row)
            node_for(row)&.answered_for = row.name
          end

          def add_entry(row)
            tree_for(row.uuid).entry_point = row.identity
          end

          def add_inner_entry(row)
            tree_for(row.uuid).inner_entry(row.identity)
          end

          def add_value(row)
            node_for(row)&.value(row.role, row.key, row.print)
          end

          def close(row)
            node = node_for(row)
            return unless node

            yield node
            stack = stack_for(row.uuid)
            stack.pop(above(stack) { |open| open.equal?(node) }.succ)
          end

          def finish(tree)
            tree.nodes.reverse_each { |node| node.parent&.last_step = [node.parent.last_step, node.last_step].max }
          end
        end
      end
    end
  end
end
