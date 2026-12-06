# frozen_string_literal: true

# no-unit-test: document_spec.rb, report_spec.rb

module RuntimeAnalysis
  module Query
    module Report
      Related = Struct.new(:location, :message, keyword_init: true)
    end
  end
end
