# frozen_string_literal: true

require_relative "graph"

module RuntimeAnalysis
  module Query
    module Index
      class Shapes
        Shape = Struct.new(:classes, :messages, :elements, :keys, :spec_calls, :run_calls, :senders, :inferred,
                           keyword_init: true)

        class Shape
          def calls = spec_calls + run_calls
          def nil_count = classes.fetch("NilClass", 0)
          def message_names = messages.keys
          def class_names = classes.keys
          def empty? = classes.empty?

          def merge(other)
            inside = %i[elements keys].to_h { |part| [part, held(other, part)] }
            self.class.new(**tallies(other), **counts(other), **inside, inferred: inferred && other.inferred)
          end

          def held(other, part) = [self[part], other[part]].compact.reduce(:merge)

          def tallies(other)
            %i[classes messages senders].to_h do |part|
              [part, self[part].to_h.merge(other[part].to_h) { |_, here, there| here + there }]
            end
          end

          def counts(other)
            { spec_calls: spec_calls + other.spec_calls, run_calls: run_calls + other.run_calls }
          end
        end

        def self.classes_only(graph) = new(graph, messages: false)
        def self.shape(**) = Shape.new(**)

        def initialize(graph, messages: true)
          @graph = graph
          @messages = messages
        end

        def return_shape(identity) = returns_of(@graph.nodes_of(identity))
        def argument_shape(identity, position) = arguments_of(@graph.nodes_of(identity), position)
        def kwarg_shape(identity, name) = keywords_of(@graph.nodes_of(identity), name)

        def returns_of(nodes)
          returned = nodes.select(&:returned?)
          shape(returned, &:return).tap { |result| result.elements = element_shape(returned) }
        end

        def arguments_of(nodes, position)
          given(nodes) { |node| node.call.args.at(position) }
        end

        def keywords_of(nodes, name)
          given(nodes) { |node| kwarg(node, name) }
        end

        def receivers_of(nodes)
          result = empty_shape
          sent_to_instances(nodes).each { |node| tally(result, node, node.callee.klass, received(node)) }
          result
        end

        def messages_to(tree, oid, after:, before: nil)
          return [] if oid.nil? || oid.zero?

          tree.nodes.select { |node| node.call.receiver_oid == oid && within?(node.step, after, before) }
        end

        private

        def sent_to_instances(nodes)
          nodes.reject { |node| node.callee.class_method }
        end

        def given(nodes, &value)
          shape(nodes.select(&value), inside: true, &value)
        end

        def received(node) = messages_for(node, node.call.receiver_oid, false)

        def within?(step, after, before)
          step > after && (before.nil? || step <= before)
        end

        def shape(nodes, inside: false, &value)
          result = empty_shape
          nodes.each { |node| add(result, node, value.call(node), inside) }
          result
        end

        def add(result, node, value, inside)
          tally(result, node, value.klass, messages_for(node, value.oid, inside))
        end

        def element_shape(returned)
          result = empty_shape
          returned.each do |node|
            node.return.elements.each { |el| tally(result, node, el.klass, messages_for(node, el.oid, false)) }
          end
          result
        end

        def messages_for(node, oid, inside)
          return [] unless @messages

          return messages_to(node.tree, oid, after: node.last_step) unless inside

          messages_to(node.tree, oid, after: node.step, before: node.last_step)
        end

        def tally(result, node, klass, messages)
          result.classes[klass] += 1
          messages.each { |message| sent(result, message) }
          count_origin(result, node)
        end

        def sent(result, message)
          result.messages[message.callee.name] += 1
          result.senders[[message.callee.identity, message.container.identity]] += 1
        end

        def count_origin(result, node)
          node.tree.spec? ? result.spec_calls += 1 : result.run_calls += 1
        end

        def empty_shape
          Shape.new(classes: Hash.new(0), messages: Hash.new(0), senders: Hash.new(0), spec_calls: 0,
                    run_calls: 0)
        end

        def kwarg(node, name)
          node.kwargs&.kwargs&.find { |kw| kw.name == name }
        end
      end
    end
  end
end
