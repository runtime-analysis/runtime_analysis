# frozen_string_literal: true

# no-unit-test: verify_mock_spec.rb

module RuntimeAnalysis
  module Query
    module Tools
      class Stubs
        ASSIGNMENT =
          /\A\s*(\w+)\s*=\s*(?:instance_double|class_double|object_double)\(\s*"?([A-Z]\w*(?:::\w+)*)"?\s*[,)]/
        Resolved = Struct.new(:stub, :identity, keyword_init: true)
        ANY_INSTANCE = %i[allow_any_instance expect_any_instance].freeze

        def initialize(static, project)
          @static = static
          @project = project
        end

        def under(path)
          @static.stubs.select { |stub| stub.message && stub.file.start_with?(path) }
                 .filter_map { |stub| resolve(stub) }
        end

        def resolve(stub)
          klass = stub.klass || local_double_class(stub)
          return nil unless klass

          Resolved.new(stub: stub, identity: "#{klass}#{class_method?(stub) ? "." : "#"}#{stub.message}")
        end

        private

        def class_method?(stub)
          return false if ANY_INSTANCE.include?(stub.kind)

          stub.kind == :class_double || stub.receiver.match?(/\A[A-Z][\w:]*\z/)
        end

        def local_double_class(stub)
          return nil unless stub.receiver&.match?(/\A\w+\z/)

          assignment = example_lines(stub).reverse_each.find { |line| line.match?(/\A\s*#{stub.receiver}\s*=/) }
          assignment && assignment[ASSIGNMENT, 2]
        end

        def example_lines(stub)
          first = stub.example_location.to_s.split(":").last.to_i
          first.upto(stub.line).filter_map { |number| @project.source_line(stub.file, number) }
        end
      end
    end
  end
end
