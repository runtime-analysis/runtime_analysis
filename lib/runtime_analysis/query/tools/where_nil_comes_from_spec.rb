# frozen_string_literal: true

require "runtime_analysis/query"
require "support/synthetic_graph"

module RuntimeAnalysis
  module Query
    module Tools
      RSpec.describe WhereNilComesFrom, mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhereNilComesFrom*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:graph) { Index.load(RecordedFixture.dir) }

        subject(:tool) { described_class.new(graph, project: Project.new(File.dirname(RecordedFixture.dir))) }

        it "ties a nil return to the error the caller raised right after, and says nothing else" do
          expect(Report.text(tool.call(method: "Fx::Curriculum#next_after"))).to eq <<~TEXT
            Fx::Curriculum#next_after
            \u00b7 nil returns and nil arguments
            Fx::Curriculum#next_after  returned nil
              1 of 1 app runs \u00b7 0 of 0 spec calls
              1 of 1 unwound with NoMethodError in Fx::Scheduler#advance (app/fx.rb:39)
          TEXT
        end

        it "reports a method that never returned or received nil" do
          text = Report.text(tool.call(method: "Fx::Report#summary_line"))
          expect(text).to include("no nil returned or received")
        end

        it "ranks every method by nil returns when no method is given" do
          doc = tool.call
          expect(doc.blocks.first.rows.first).to eq ["Fx::Curriculum#next_after", 1, 0]
        end
      end

      RSpec.describe WhereNilComesFrom, "when nil is one answer among others, or is passed in", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhereNilComesFrom*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:found) do
          [{ site: "spec/catalog_spec.rb", spec: true, calls: [{ call: "Catalog#find", at: 4, returns: "NilClass" }] },
           { count: 2, calls: [{ call: "Catalog#find", returns: "Book" }] },
           { calls: [{ call: "Catalog#find", returns: "Pamphlet" }] }]
        end
        let(:placed) do
          [{ count: 2, calls: [{ call: "Shelf#place", args: %w[Book NilClass NilClass], returns: "Shelf" }] },
           { calls: [{ call: "Shelf#place", args: %w[NilClass Integer], returns: "Shelf" }] }]
        end
        let(:graph) { Index.synthetic.build(files: {}, trees: found + placed) }

        subject(:tool) { described_class.new(graph, project: Index.synthetic.project) }

        def answer(method) = Report.text(tool.call(method: method))

        it "says what the method returned the rest of the time" do
          expect(answer("Catalog#find")).to include("  0 of 3 app runs \u00b7 1 of 1 spec calls\n",
                                                    "otherwise returned Book 2 \u00b7 Pamphlet 1")
        end

        it "counts the calls of a tree with no entry point apart from both" do
          graph.run_trees.first(2).each { |tree| tree.entry_point = nil }

          expect(answer("Catalog#find"))
            .to include("  0 of 1 app runs \u00b7 1 of 1 spec calls \u00b7 0 of 2 calls with no entry point\n")
        end

        it "counts the nils such a tree returned" do
          graph.spec_trees.each { |tree| tree.entry_point = nil }

          expect(answer("Catalog#find"))
            .to include("  0 of 3 app runs \u00b7 0 of 0 spec calls \u00b7 1 of 1 call with no entry point\n")
        end

        it "ties no error to a nil returned straight to a spec" do
          expect(answer("Catalog#find")).not_to include("unwound")
        end

        it "says which arguments were given nil, and in how many calls" do
          text = answer("Shelf#place")

          expect(text).to include("Shelf#place  received nil at arg 2, arg 3 in 2 calls",
                                  "Shelf#place  received nil at arg 1 in 1 call")
          expect(text).not_to include("returned nil", "no nil returned or received")
        end

        it "counts the calls given nil when ranking the whole app" do
          expect(tool.call.blocks.first.rows).to eq [["Catalog#find", 1, 0], ["Shelf#place", 0, 3]]
        end
      end

      RSpec.describe WhereNilComesFrom, "when the nil did no harm, or the method also raised", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhereNilComesFrom*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:lent) { { call: "Desk#lend", returns: "Loan", calls: [{ call: "Catalog#find", returns: "NilClass" }] } }
        let(:lost) { { call: "Catalog#find", raises: { klass: "KeyError", file: "app/models/catalog.rb", line: 9 } } }
        let(:graph) { Index.synthetic.build(files: {}, trees: [{ calls: [lent] }, { calls: [lost] }]) }

        subject(:tool) { described_class.new(graph, project: Index.synthetic.project) }

        it "ties no error to a nil the caller carried on with, and counts no raise as an answer" do
          expect(Report.text(tool.call(method: "Catalog#find"))).to eq <<~TEXT
            Catalog#find
            \u00b7 nil returns and nil arguments
            Catalog#find  returned nil
              1 of 2 app runs \u00b7 0 of 0 spec calls
          TEXT
        end
      end

      RSpec.describe WhereNilComesFrom, "ranking the whole app", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhereNilComesFrom*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:trees) do
          [{ calls: [{ call: "Quiet#hum", args: %w[Integer], returns: "Integer" }] },
           { calls: [{ call: "Shelf#place", args: %w[NilClass], returns: "Shelf" }] },
           { calls: [{ call: "Catalog#find", returns: "NilClass" }] },
           { calls: [{ call: "Index#lookup", args: %w[NilClass], returns: "NilClass" }] },
           { calls: [{ call: "Index#lookup", args: %w[NilClass], returns: "Page" }] },
           { count: 2, calls: [{ call: "Ledger#post", returns: "NilClass" }] },
           { count: 3, calls: [{ call: "Bin#drop", args: %w[NilClass], returns: "Bin" }] }]
        end
        let(:graph) { Index.synthetic.build(files: {}, trees: trees) }

        subject(:tool) { described_class.new(graph, project: Index.synthetic.project) }

        it "lists the methods that met nil, most nil returns first and then most nil arguments" do
          expect(Report.text(tool.call)).to eq <<~TEXT
            nil across the app
            \u00b7 methods that returned nil, most often first
              Ledger#post   2  0
              Index#lookup  1  2
              Catalog#find  1  0
              Bin#drop      0  3
              Shelf#place   0  1
          TEXT
        end

        it "names the three columns for a reader of the structured answer" do
          expect(Report.to_h(tool.call)[:blocks].first[:columns])
            .to eq ["method", "nil returns", "nil arguments"]
        end
      end
    end
  end
end
