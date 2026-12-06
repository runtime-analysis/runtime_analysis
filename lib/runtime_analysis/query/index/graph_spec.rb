# frozen_string_literal: true

require "runtime_analysis/query/index/graph"
require "support/synthetic_graph"

module RuntimeAnalysis
  module Query
    module Index
      RSpec.describe Graph do
        subject(:graph) { described_class.load(RecordedFixture.dir) }

        it "lists every recorded method with where it is defined" do
          unlock = graph.method("Fx::Enrollment#unlock_next")
          expect(unlock.klass).to eq "Fx::Enrollment"
          expect(unlock.name).to eq "unlock_next"
          expect(unlock.location).to end_with("app/fx.rb:35")
          expect(graph.method("Fx::Curriculum.for").class_method).to be true
          expect(graph.methods.map(&:identity)).not_to include("Fx::Report#legacy_totals")
        end

        it "counts callers of a method with their call sites and spec/run split" do
          callers = graph.callers_of("Fx::Curriculum#unlocked_for")

          expect(callers.keys).to eq ["Fx::Enrollment#unlock_next"]
          edge = callers["Fx::Enrollment#unlock_next"]
          expect(edge.count).to eq 4
          expect(edge.spec_count).to eq 1
          expect(edge.run_count).to eq 3
          expect(edge.call_sites.keys.first).to end_with("app/fx.rb:35")
        end

        it "counts callees of a method" do
          callees = graph.callees_of("Fx::Enrollment#unlock_next")

          expect(callees.keys).to include("Fx::Curriculum#unlocked_for", "Fx::Book#unlocked?", "Fx::Book#title")
          expect(callees["Fx::Book#unlocked?"].count).to eq 8
        end

        it "holds every call one method made to another as a single edge" do
          edges = graph.edges
          unlocking = edges.select { |edge| edge.callee == "Fx::Curriculum#unlocked_for" }

          expect(unlocking.map(&:caller)).to eq ["Fx::Enrollment#unlock_next"]
          expect(unlocking.first.count).to eq 4
          expect(edges.sum(&:count)).to eq(graph.trees.sum { |tree| tree.nodes.size })
        end

        it "locates a method the recorder had no line for by its file alone" do
          Dir.mktmpdir do |dir|
            rows = [[0, 1, "K"], [0, 2, "k.rb"], [0, 3, "a"], [0, 4, "(main)"],
                    [1, "7-1", 1, 2, 1, 4, false, 4, 2, 1, 1, false, 3, 2, -1]]
            File.write(File.join(dir, "query_parameters.json"), rows.map(&:to_json).join("\n"))

            expect(described_class.load(dir).method("K#a").location).to eq "k.rb"
          end
        end

        it "gives every node its tree so a rollup can be traced back" do
          node = graph.nodes_of("Fx::Curriculum#archived_books").first
          expect(node.tree.entry_point).to end_with("curriculum_spec.rb:40")
        end

        context "with a few calls" do
          subject(:small) do
            SyntheticGraph.build(files: {},
                                 calls: [{ from: "Message#deliver", to: "Room#receive", count: 2, spec: true },
                                         { from: "Webhook#reply", to: "Room#receive" },
                                         { from: "Room#receive", to: "Pusher#push" }])
          end

          def ends(edges) = edges.transform_values { |edge| [edge.caller, edge.callee, edge.count] }

          it "describes a method by what the recorder saw of it" do
            expect(small.method("Room#receive")).to eq Graph.method_entry(
              identity: "Room#receive", klass: "Room", name: "receive", class_method: false,
              file: "/proj/app/models/room.rb", line: 3
            )
          end

          it "knows nothing of a method no run called" do
            expect(small.method("Room#gone")).to be_nil
            expect(small.nodes_of("Room#gone")).to eq []
            expect([small.callers_of("Room#gone"), small.callees_of("Room#gone")]).to eq [{}, {}]
          end

          it "names both ends of every edge into a method and out of it" do
            expect(ends(small.callers_of("Room#receive"))).to eq(
              "Message#deliver" => ["Message#deliver", "Room#receive", 2],
              "Webhook#reply" => ["Webhook#reply", "Room#receive", 1],
              "#{MAIN}##{MAIN}" => ["#{MAIN}##{MAIN}", "Room#receive", 1]
            )
            expect(ends(small.callees_of("Room#receive"))).to eq("Pusher#push" => ["Room#receive", "Pusher#push", 1])
          end

          it "groups the calls into a method into edges by whatever names their caller" do
            by_spec = small.edges_by("Room#receive") { |node| node.tree.spec? ? "spec" : "run" }

            expect(by_spec.map { |edge| [edge.caller, edge.callee, edge.count] })
              .to eq [["spec", "Room#receive", 2], ["run", "Room#receive", 2]]
          end

          it "prints as its class with how many methods and edges it holds, so a failure that shows one stays short" do
            expect(small.inspect).to eq "#<RuntimeAnalysis::Query::Index::Graph 4 methods, 6 edges>"
          end

          it "tells the trees a spec made from the ones a run made" do
            expect(small.spec_trees).to eq small.trees.first(2)
            expect(small.run_trees).to eq small.trees.last(2)
          end
        end

        it "keeps the recording it was built from" do
          Dir.mktmpdir do |dir|
            File.write(File.join(dir, "query_parameters.json"), [0, 1, "K"].to_json)
            recording = Reading.load(dir)

            expect(described_class.new(recording).recording).to equal recording
          end
        end
      end
    end
  end
end
