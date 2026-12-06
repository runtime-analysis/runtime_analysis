# frozen_string_literal: true

require "runtime_analysis/query"
require "support/synthetic_graph"
require "support/written_project"

module RuntimeAnalysis
  module Query
    module Tools
      RSpec.describe WhoActuallyAnswered, mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhoActuallyAnswered*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:graph) { Index.load(RecordedFixture.dir) }

        subject(:tool) { described_class.new(graph, project: Project.new(File.dirname(RecordedFixture.dir))) }

        it "lists the classes that answered at a call site, split by origin" do
          doc = tool.call(target: "app/fx.rb:35")

          expect(doc.title).to eq "def unlock_next = curriculum.unlocked_for(student).select(&:unlocked?).map(&:title)"
          expect(doc.blocks.first.rows).to include(["Fx::Book#unlocked?", 6, 2], ["Fx::Curriculum#unlocked_for", 3, 1])
        end

        it "names the classes that define the message and never answered at the site" do
          text = Report.text(tool.call(target: "app/fx.rb:18"))

          expect(text).to include("Fx::Book#initialize", "Fx::Curriculum#initialize")
          expect(text).to include("never answered here    Fx::Enrollment")
        end

        it "leaves that line out when every class defining the message answered" do
          expect(Report.text(tool.call(target: "app/fx.rb:35"))).not_to include("never answered here")
        end

        it "answers with no rows for a line nothing was called from" do
          doc = tool.call(target: "app/fx.rb:2")

          expect(doc.title).to eq "class Book"
          expect(doc.blocks.map(&:rows)).to eq [[]]
        end

        it "lists a method's call sites when given a method" do
          doc = tool.call(target: "Fx::Book#unlocked?")
          expect(doc.blocks.first.rows).to eq [["app/fx.rb:35", 8]]
        end
      end

      RSpec.describe WhoActuallyAnswered, "at a call site several classes answered", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhoActuallyAnswered*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:root) do
          WrittenProject.root(
            "app/desk.rb" => "class Desk\n  def serve(item) = item.price\nend\n",
            "app/items.rb" => %w[Zine Map Book Atlas].map { |name| "class #{name}\n  def price = 1\nend\n" }.join
          )
        end
        let(:trees) do
          [{ calls: [served("Zine#price")] },
           { site: "spec/desk_spec.rb", spec: true, calls: [served("Zine#price")] },
           { count: 2, calls: [served("Book#price")] },
           { calls: [served("Print#price")] },
           { site: "spec/desk_spec.rb", spec: true, count: 2, calls: [served("Print#price")] },
           { calls: [{ call: "Shop#open", calls: [{ call: "Till#ring", at: 2 }] }] }]
        end
        let(:files) { { "Desk" => "app/desk.rb", "Shop" => "app/shop.rb" } }
        let(:graph) { Index.synthetic.build(files: files, trees: trees, root: root) }

        subject(:tool) { described_class.new(graph, project: Project.new(root)) }

        def served(answerer) = { call: "Desk#serve", calls: [{ call: answerer, at: 2, returns: "Integer" }] }

        it "ranks who answered there by app runs and then spec calls, and names in order who never did" do
          expect(Report.text(tool.call(target: "app/desk.rb:2"))).to eq <<~TEXT
            def serve(item) = item.price
            \u00b7 app/desk.rb:2
              answered by  app runs  spec calls
              Book#price          2           0
              Print#price         1           2
              Zine#price          1           1
            never answered here    Atlas, Map
          TEXT
        end

        it "counts a call from a tree with no entry point in neither column, and says how many there were" do
          graph.run_trees.select { |tree| tree.classes.include?("Book") }.each { |tree| tree.entry_point = nil }

          expect(Report.text(tool.call(target: "app/desk.rb:2"))).to eq <<~TEXT
            def serve(item) = item.price
            \u00b7 app/desk.rb:2
              answered by  app runs  spec calls
              Print#price         1           2
              Zine#price          1           1
              Book#price          0           0
            2 calls with no entry point, counted in neither column
            never answered here    Atlas, Map
          TEXT
        end
      end

      RSpec.describe WhoActuallyAnswered, "without the source to read", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhoActuallyAnswered*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:served) { { calls: [{ call: "Desk#serve", calls: [{ call: "Zine#price", at: 8 }] }] } }
        let(:calls) do
          [{ from: "Desk#serve", to: "Zine#price", line: 7 },
           { from: "Shop#open", to: "Zine#price", line: 3, count: 3 },
           { from: "Fair#stall", to: "Zine#price", line: 5, count: 2 }]
        end

        def tool(**scenario)
          described_class.new(Index.synthetic.build(files: {}, **scenario), project: Index.synthetic.project)
        end

        it "titles the answer with the call site" do
          expect(Report.text(tool(trees: [served]).call(target: "app/models/desk.rb:8"))).to eq <<~TEXT
            app/models/desk.rb:8
            \u00b7 app/models/desk.rb:8
              answered by  app runs  spec calls
              Zine#price          1           0
          TEXT
        end

        it "keeps those who answered as often in the order they first answered, however many they are" do
          answerers = %w[Zine Map Book Atlas Print Card Poster Folio Chart].map { |name| "#{name}#price" }
          trees = answerers.map { |answerer| { calls: [{ call: "Desk#serve", calls: [{ call: answerer, at: 8 }] }] } }

          expect(tool(trees: trees).call(target: "app/models/desk.rb:8").blocks.first.rows.map(&:first)).to eq answerers
        end

        it "reads a line number written with a leading zero as the same line" do
          doc = tool(trees: [served]).call(target: "app/models/desk.rb:08")

          expect(doc.blocks.first.rows).to eq [["Zine#price", 1, 0]]
        end

        it "lists a method's call sites, busiest first" do
          expect(Report.text(tool(calls: calls).call(target: "Zine#price"))).to eq <<~TEXT
            Zine#price
            \u00b7 call sites; ask again with one of them
              app/models/shop.rb:3  3
              app/models/fair.rb:5  2
              app/models/desk.rb:7  1
          TEXT
        end

        it "names the two columns of the call sites for a reader of the structured answer" do
          columns = Report.to_h(tool(calls: calls).call(target: "Zine#price"))[:blocks].first[:columns]

          expect(columns).to eq %w[site calls]
        end
      end
    end
  end
end
