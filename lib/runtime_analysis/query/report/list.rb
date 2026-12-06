# frozen_string_literal: true

# no-unit-test: document_spec.rb

module RuntimeAnalysis
  module Query
    module Report
      List = Struct.new(:items, keyword_init: true)
      class List
        def size = items.size
        def first(count) = List.new(items: items.first(count))
      end
    end
  end
end
