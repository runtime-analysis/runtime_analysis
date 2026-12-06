# frozen_string_literal: true

require "runtime_analysis/query/index/signatures/active_support"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        RSpec.describe ActiveSupport do
          it "says what each addition returns, by the class it is added to" do
            expect(described_class.returns.dig("String", "squish")).to eq ["String"]
            expect(described_class.returns.dig("Numeric", "days")).to eq ["ActiveSupport::Duration"]
            expect(described_class.returns.keys).to eq %w[String Numeric Hash Object]
          end
        end
      end
    end
  end
end
