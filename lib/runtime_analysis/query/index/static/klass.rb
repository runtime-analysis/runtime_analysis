# frozen_string_literal: true

# no-unit-test: asserted through ../static_spec.rb, through Static#classes.

module RuntimeAnalysis
  module Query
    module Index
      class Static
        Klass = Struct.new(:name, :file, :line, keyword_init: true)
      end
    end
  end
end
