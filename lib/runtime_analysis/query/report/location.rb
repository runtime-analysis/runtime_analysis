# frozen_string_literal: true

# no-unit-test: document_spec.rb, report_spec.rb

module RuntimeAnalysis
  module Query
    module Report
      Location = Struct.new(:file, :line, keyword_init: true)
      class Location
        def to_s = line ? "#{file}:#{line}" : file.to_s
      end
    end
  end
end
