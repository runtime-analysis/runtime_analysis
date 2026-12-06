# frozen_string_literal: true

# no-unit-test: asserted through ../static_spec.rb, through #changed_methods.

module RuntimeAnalysis
  module Query
    module Index
      class Static
        class ChangeSet
          attr_reader :methods, :spec_files

          def initialize(methods:, spec_files:)
            @methods = methods
            @spec_files = spec_files
          end
        end
      end
    end
  end
end
