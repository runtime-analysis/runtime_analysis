# frozen_string_literal: true

# no-unit-test: asserted through rows_spec.rb and path_spec.rb, which read frames off decoded rows.

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        Frame = Struct.new(:klass, :class_method, :name, :file, :line)

        class Frame
          def identity
            "#{klass}#{class_method ? "." : "#"}#{name}"
          end

          def main?
            klass == MAIN
          end

          def location
            line ? "#{file}:#{line}" : file
          end
        end
      end
    end
  end
end
