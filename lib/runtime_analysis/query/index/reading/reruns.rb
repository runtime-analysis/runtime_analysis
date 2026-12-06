# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        class Reruns
          def initialize(trees)
            @runs = trees.select { |tree| replaceable?(tree) }.group_by(&:entry_point)
                         .transform_values { |recorded| recorded.map(&:run) }
          end

          def superseded?(tree)
            replaceable?(tree) && @runs.fetch(tree.entry_point).any? { |run| stands_in?(run, tree.run) }
          end

          private

          def replaceable?(tree)
            tree.spec? && !tree.run&.started_at.to_s.empty?
          end

          def stands_in?(later, run)
            later.started_at > run.started_at && later.tier.to_i >= run.tier.to_i
          end
        end
      end
    end
  end
end
