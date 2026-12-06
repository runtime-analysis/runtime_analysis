# frozen_string_literal: true

# no-unit-test: asserted through tree_builder_spec.rb, whose builder links every node it makes.

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        class Node
          attr_reader :call, :parent, :children, :depth, :values
          attr_accessor :return, :unwind, :kwargs, :last_step, :tree, :answered_for

          def initialize(call, parent)
            @call = call
            @children = []
            @last_step = step
            attach(parent)
          end

          def attach(parent)
            @parent = parent
            @depth = parent ? parent.depth + 1 : 0
            parent&.children&.push(self)
          end

          def value(role, key, print)
            @values ||= Values.new
            values.set(role, key, print)
          end

          def step = call.step
          def callee = call.callee
          def container = call.container
          def method_identity = callee.identity
          def raised? = !unwind.nil?
          def returned? = !self.return.nil?

          def return_klass
            self.return&.klass
          end
        end
      end
    end
  end
end
