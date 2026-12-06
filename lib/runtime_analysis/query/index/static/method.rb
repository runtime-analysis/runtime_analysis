# frozen_string_literal: true

# no-unit-test: asserted through ../static_spec.rb, whose #methods and #changed_methods examples read each field.

module RuntimeAnalysis
  module Query
    module Index
      class Static
        Method = Struct.new(:identity, :klass, :name, :class_method, :visibility, :file, :line, :end_line, :params,
                            keyword_init: true)

        class Method
          def public? = visibility == :public
          def covers?(from, to) = line <= to && end_line >= from
        end
      end
    end
  end
end
