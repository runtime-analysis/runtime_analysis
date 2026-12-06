# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        class Tree
          SPEC_ENTRY = %r{\A(\./)?(spec|test)/|_(spec|test)\.rb:\d+\z}

          attr_reader :uuid, :nodes, :roots, :inner_entries
          attr_accessor :entry_point, :run

          def initialize(uuid)
            @uuid = uuid
            @nodes = []
            @roots = []
            @by_step = {}
            @inner_entries = []
          end

          def inner_entry(identity)
            inner_entries << identity unless inner_entries.include?(identity)
          end

          def mentions?(text)
            [entry_point.to_s, *inner_entries, *roots.map(&:method_identity)].any? { |named| named.include?(text) }
          end

          def pid
            uuid.split("-").first.to_i
          end

          def spec?
            SPEC_ENTRY.match?(entry_point)
          end

          def run?
            !entry_point.nil? && !spec?
          end

          def unknown?
            entry_point.nil?
          end

          def by_step(step)
            @by_step[step]
          end

          def add(node)
            nodes << node
            @by_step[node.step] = node
            roots << node if node.parent.nil?
          end

          def depth
            nodes.map(&:depth).max.to_i + 1
          end

          def classes
            nodes.map { |node| node.callee.klass }.uniq
          end
        end
      end
    end
  end
end
