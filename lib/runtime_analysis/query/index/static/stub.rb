# frozen_string_literal: true

# no-unit-test: asserted through ../static_spec.rb, whose #stubs examples read each field.

module RuntimeAnalysis
  module Query
    module Index
      class Static
        Stub = Struct.new(:kind, :klass, :receiver, :message, :returns, :file, :line, :example_location,
                          :description, keyword_init: true)
      end
    end
  end
end
