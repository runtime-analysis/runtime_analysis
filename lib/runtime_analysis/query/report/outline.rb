# frozen_string_literal: true

# no-unit-test: document_spec.rb

module RuntimeAnalysis
  module Query
    module Report
      Outline = Struct.new(:lines, keyword_init: true)
      class Outline
        def size = lines.size
        def first(count) = Outline.new(lines: lines.first(count))
      end
    end
  end
end
