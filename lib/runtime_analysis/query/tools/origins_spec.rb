# frozen_string_literal: true

require "runtime_analysis/query"
require "support/synthetic_graph"

module RuntimeAnalysis
  module Query
    module Tools
      RSpec.describe Origins do
        let(:twice_in_each_of_two_examples) do
          { site: "spec/ledger_spec.rb", spec: true, count: 2,
            calls: [{ call: "Ledger#void", at: 3 }, { call: "Ledger#void", at: 4 }] }
        end
        let(:twice_in_one_run) { { calls: [{ call: "Ledger#void", at: 3 }, { call: "Ledger#void", at: 4 }] } }
        let(:graph) do
          Index.synthetic.build(files: {}, trees: [twice_in_each_of_two_examples, twice_in_one_run],
                                calls: [{ from: "Gift#apply", to: "Ledger#void", count: 3 },
                                        { from: "Gift#apply", to: "Ledger#post", spec: true }])
        end
        let(:voids) { graph.nodes_of("Ledger#void") }

        it "says how many spec examples and app runs the calls came from, however often each made one" do
          expect(described_class.phrase(voids)).to eq "from 1 spec example and 4 app runs"
          expect(described_class.phrase(graph.nodes_of("Ledger#post"))).to eq "from 1 spec example and 0 app runs"
          expect(described_class.phrase([])).to eq "from 0 spec examples and 0 app runs"
        end

        it "splits calls into those a spec made, those an app run made and those nothing stamped" do
          expect(described_class.split(voids)).to eq [4, 5, 0]

          unstamp(2)
          expect(described_class.split(voids)).to eq [4, 2, 3]
        end

        def unstamp(runs)
          graph.run_trees.last(runs).each { |tree| tree.entry_point = nil }
        end

        it "counts the trees with no entry point apart from the app runs" do
          unstamp(1)
          expect(described_class.phrase(voids))
            .to eq "from 1 spec example and 3 app runs and 1 call tree with no entry point"

          unstamp(2)
          expect(described_class.phrase(voids))
            .to eq "from 1 spec example and 1 app run and 3 call trees with no entry point"
        end

        it "says what belongs to neither an example nor a run" do
          expect(described_class.unplaced(1, "call")).to eq "1 call with no entry point"
          expect(described_class.unplaced(2, "call tree")).to eq "2 call trees with no entry point"
        end

        it "lists messages most sent first, and by name among those sent as often" do
          expect(described_class.messages("weeks" => 1, "title" => 3, "author" => 1)).to eq "#title #author #weeks"
        end

        it "lists classes the same way, each with its count" do
          expect(described_class.classes("Voucher" => 1, "Money" => 2, "Coupon" => 1))
            .to eq "Money 2 · Coupon 1 · Voucher 1"
        end

        it "counts two classes, and names a class that was the only one without a count" do
          expect(described_class.classes("Money" => 2, "Voucher" => 1)).to eq "Money 2 · Voucher 1"
          expect(described_class.classes("Money" => 2)).to eq "Money"
        end
      end
    end
  end
end
