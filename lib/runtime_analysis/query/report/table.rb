# frozen_string_literal: true

# no-unit-test: document_spec.rb

module RuntimeAnalysis
  module Query
    module Report
      Table = Struct.new(:columns, :rows, :header, keyword_init: true)
      class Table
        def size = rows.size
        def first(count) = Table.new(columns: columns, rows: rows.first(count), header: header)
      end
    end
  end
end
