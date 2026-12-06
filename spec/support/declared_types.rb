# frozen_string_literal: true

require "runtime_analysis/query/index/signatures/sorbet"
require "runtime_analysis/query/index/signatures/written"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module DeclaredTypes
          Sources = Struct.new(:signatures, :declarations)

          module_function

          def in(text)
            core = Signatures.core
            read = Sorbet.read(text)
            table = Written.resolved(read, core.names | read.keys)
            Sources.new(core.with(table), Signatures.new(table, {}))
          end
        end

        def self.declared_types(text) = DeclaredTypes.in(text)
      end

      def self.declared_types(text) = Signatures.declared_types(text)
    end
  end
end
