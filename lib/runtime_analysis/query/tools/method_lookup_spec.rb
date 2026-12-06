# frozen_string_literal: true

require "runtime_analysis/query"
require "support/synthetic_graph"

module RuntimeAnalysis
  module Query
    module Tools
      RSpec.describe MethodLookup do
        let(:graph) do
          Index.synthetic.build(files: {}, calls: [{ from: "Shop#open", to: "Till#total" },
                                                   { from: "Shop#open", to: "Basket#total" },
                                                   { from: "Shop#open", to: "Till.mint" }])
        end

        def resolve(typed) = described_class.resolve(graph, typed)

        it "takes a recorded method's full name as it is" do
          expect(resolve("Till#total")).to eq "Till#total"
        end

        it "finds an instance method or a class method by its bare name when only one has it" do
          expect([resolve("open"), resolve("mint")]).to eq ["Shop#open", "Till.mint"]
        end

        it "says so when nothing recorded has the name, bare or in full" do
          expect { resolve("refund") }.to raise_error(UnknownMethod, "no recorded method matches refund")
          expect { resolve("Till#refund") }.to raise_error(UnknownMethod, "no recorded method matches Till#refund")
        end

        it "lists in order the methods a bare name could mean" do
          expect { resolve("total") }.to raise_error(UnknownMethod, "total is ambiguous: Basket#total, Till#total")
        end
      end
    end
  end
end
