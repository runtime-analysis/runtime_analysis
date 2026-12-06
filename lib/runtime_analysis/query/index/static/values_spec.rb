# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"
require "runtime_analysis/query/index/static"

module RuntimeAnalysis
  module Query
    module Index
      class Static
        RSpec.describe Values do
          def klass_of(source)
            described_class.klass_of(RubyParsing.tree_of(source).statements.body.first, {})
          end

          it "tells a class it could not work out from one it could" do
            expect(described_class.unknown?(klass_of("compute(1)"))).to be true
            expect(described_class.unknown?(klass_of("Tally.new"))).to be false
            expect(described_class.unknown?(klass_of(":open"))).to be false
          end
        end
      end
    end
  end
end
