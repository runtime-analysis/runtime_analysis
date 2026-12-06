# frozen_string_literal: true

# no-unit-test: asserted through novelty_spec.rb, which runs the novelty gate examples against it.

module RuntimeAnalysis
  module Trace
    module Pure
      class Novelty
        DEFAULT_RESAMPLE = 64

        attr_reader :recorded, :skipped

        def initialize(resample: DEFAULT_RESAMPLE)
          @resample = resample
          @seen = Set.new
          @recorded = 0
          @skipped = 0
        end

        attr_writer :resample

        def record?(path_hash)
          @seen.add?(path_hash) || due? ? kept : dropped
        end

        private

        def due? = (@since += 1) >= @resample

        def kept
          @since = 0
          @recorded += 1
          true
        end

        def dropped
          @skipped += 1
          false
        end
      end
    end
  end
end
