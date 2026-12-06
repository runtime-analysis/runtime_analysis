# frozen_string_literal: true

# no-unit-test: document_spec.rb

module RuntimeAnalysis
  module Query
    module Report
      module OneRow
        def size = 1
        def first(_count) = self
      end
    end
  end
end
