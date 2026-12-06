# frozen_string_literal: true

# no-unit-test: document_spec.rb

require_relative "one_row"

module RuntimeAnalysis
  module Query
    module Report
      Text = Struct.new(:lines, keyword_init: true) { include OneRow }
    end
  end
end
