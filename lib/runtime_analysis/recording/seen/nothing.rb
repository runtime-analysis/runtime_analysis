# frozen_string_literal: true

# no-unit-test: asserted through seen_spec.rb, which counts nothing through Seen.nothing.

module RuntimeAnalysis
  module Recording
    class Seen
      class Nothing
        def tree(_entry_point); end

        def to_h = {}
      end
    end
  end
end
