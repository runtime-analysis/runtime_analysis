# frozen_string_literal: true

# no-unit-test: asserted through seen_spec.rb, which counts trees through Seen.

module RuntimeAnalysis
  module Recording
    class Seen
      class Tally
        SPEC_ENTRY = %r{\A(\./)?(spec|test)/|_(spec|test)\.rb:\d+\z}

        def initialize(limit)
          @trees = { "spec" => 0, "run" => 0, "unknown" => 0 }
          @entry_points = Hash.new(0)
          @capped = false
          @limit = limit
        end

        def tree(entry_point)
          @trees[kind(entry_point)] += 1
          keep(entry_point) if entry_point
        end

        def to_h
          { "trees" => @trees.dup, "entry_points" => @entry_points.size, "run_entry_points" => runs,
            "entry_points_capped" => @capped }
        end

        private

        def keep(entry_point)
          return @capped = true unless @entry_points.key?(entry_point) || @entry_points.size < @limit

          @entry_points[entry_point] += 1
        end

        def kind(entry_point)
          return "unknown" unless entry_point

          SPEC_ENTRY.match?(entry_point) ? "spec" : "run"
        end

        def runs
          @entry_points.reject { |entry_point, _| SPEC_ENTRY.match?(entry_point) }
        end
      end
    end
  end
end
