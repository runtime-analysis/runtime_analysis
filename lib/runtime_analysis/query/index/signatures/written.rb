# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Written
          SEPARATOR = "|"

          module_function

          def within(name, nesting)
            return name.delete_prefix("::") if nesting.nil? || name.start_with?("::")

            "#{nesting}#{SEPARATOR}#{name}"
          end

          def resolved(value, known)
            case value
            when Hash then value.transform_values { |each| resolved(each, known) }
            when Array then value.map { |each| resolved(each, known) }
            else settled(value, known)
            end
          end

          def settled(value, known)
            value.instance_of?(String) && value.include?(SEPARATOR) ? found(value, known) : value
          end

          def found(written, known)
            nesting, name = written.split(SEPARATOR)
            looked_up(nesting.split("::"), name, known)
          end

          def looked_up(parts, name, known)
            return name if parts.empty?

            candidate = "#{parts.join("::")}::#{name}"
            known.include?(candidate) ? candidate : looked_up(parts[...-1], name, known)
          end
        end
      end
    end
  end
end
