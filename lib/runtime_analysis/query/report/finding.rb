# frozen_string_literal: true

# no-unit-test: document_spec.rb

require_relative "one_row"

module RuntimeAnalysis
  module Query
    module Report
      Finding = Struct.new(:severity, :message, :location, :detail, :fix, :related, keyword_init: true) do
        include OneRow
      end
    end
  end
end
