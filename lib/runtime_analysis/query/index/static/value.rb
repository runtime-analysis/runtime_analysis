# frozen_string_literal: true

# no-unit-test: asserted through ../static_spec.rb (#stubs) and ../../tools/verify_mock_spec.rb, which reads unknown?.

module RuntimeAnalysis
  module Query
    module Index
      class Static
        Value = Struct.new(:klass, :elements, :source, keyword_init: true)

        class Value
          def unknown? = klass == "unknown"
        end
      end
    end
  end
end
