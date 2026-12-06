# frozen_string_literal: true

require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      RSpec.describe Reading do
        subject(:reading) { described_class.load(RecordedFixture.dir) }

        it "finds the streams and the run manifest of the process that recorded" do
          expect(reading.streams).not_to be_empty
          expect(reading.runs.keys).to eq [Process.pid]
          expect(reading.runs[Process.pid].label).to eq "fixture"
        end

        it "rebuilds one tree per top-level call, joined to its run and stamped with its entry point" do
          expect(reading.trees.size).to be >= 5
          expect(reading.trees.map { |tree| tree.run.environment }.uniq).to eq ["test"]

          spec_tree = reading.spec_trees.find { |tree| tree.entry_point.end_with?("enrollment_spec.rb:8") }
          expect(spec_tree).to be_spec
          expect(spec_tree.roots.map(&:method_identity)).to eq ["Fx::Enrollment#unlock_next"]
        end

        it "classifies request trees as runs" do
          runs = reading.run_trees.select { |tree| tree.entry_point.start_with?("GET /dashboard") }
          expect(reading.trees.reject(&:spec?).reject(&:run?)).not_to be_empty
          expect(runs).to all(be_run)
          expect(runs.size).to be >= 3
        end

        it "nests calls under the frame that made them" do
          tree = reading.spec_trees.find { |t| t.entry_point.end_with?("enrollment_spec.rb:8") }
          root = tree.roots.first
          unlocked_for = root.children.find { |node| node.method_identity == "Fx::Curriculum#unlocked_for" }

          expect(unlocked_for.depth).to eq 1
          expect(unlocked_for.children.map(&:method_identity).uniq).to include("Fx::Curriculum#eligible?")
          expect(root.children.map(&:method_identity)).to include("Fx::Book#unlocked?", "Fx::Book#title")
          expect(root.last_step).to eq tree.nodes.map(&:step).max
        end

        it "names the classes a tree's calls were made on, each once" do
          tree = reading.spec_trees.find { |t| t.entry_point.end_with?("enrollment_spec.rb:8") }

          expect(tree.classes).to contain_exactly("Fx::Enrollment", "Fx::Curriculum", "Fx::Book")
        end

        it "reads the calls written before a line that was cut short" do
          Dir.mktmpdir do |dir|
            rows = [[0, 1, "K"], [0, 2, "k.rb"], [0, 3, "a"], [0, 4, "(main)"],
                    [1, "7-1", 1, 2, 1, 4, false, 4, 2, 1, 1, false, 3, 2, 5]]
            File.write(File.join(dir, "query_parameters.json"), "#{rows.map(&:to_json).join("\n")}\n[1,\"7-1\",2,2")

            expect(described_class.load(dir).trees.flat_map(&:nodes).map(&:method_identity)).to eq ["K#a"]
          end
        end

        def record(dir, pid, started_at)
          rows = [[0, 1, "K"], [0, 2, "k.rb"], [0, 3, "a"], [0, 4, "(main)"], [0, 5, "spec/k_spec.rb:3"], [5, 1, 5],
                  [1, 1, 1, 2, 1, 4, false, 4, 2, 1, 1, false, 3, 2, 5]]
          File.write(File.join(dir, "query_parameters.json.#{pid}.1.0"), rows.map(&:to_json).join("\n"))
          File.write(File.join(dir, "run.#{pid}.json"), { pid: pid, started_at: started_at, tier: 4 }.to_json)
        end

        it "reads an example two runs recorded as the newer run saw it, and counts the tree left out" do
          Dir.mktmpdir do |dir|
            record(dir, 7, "2026-10-01T10:00:00Z")
            record(dir, 8, "2026-10-01T09:00:00Z")
            reading = described_class.load(dir)

            expect(reading.trees.map(&:uuid)).to eq ["7-1"]
            expect(reading.superseded).to eq 1
          end
        end

        it "leaves no tree out of a recording made once" do
          expect(reading.superseded).to eq 0
        end

        def segment(dir, name, *rows)
          File.write(File.join(dir, name), rows.map(&:to_json).join("\n"))
        end

        it "knows a recording of nothing but the requests errors-only recording kept" do
          Dir.mktmpdir do |dir|
            expect(described_class.load(dir).errors_only?).to be false

            segment(dir, "query_parameters.json.7.1.0", [9, 1], [10, 0, 1_795_850_600], [0, 4, "K"])
            segment(dir, "query_parameters.json.7.1.1", [0, 5, "a"], [10, 37, 1_795_850_700])
            expect(described_class.load(dir).errors_only?).to be true

            segment(dir, "query_parameters.json.8.1.0", [9, 1], [0, 10, "K"], [1, 10, 0])
            expect(described_class.load(dir).errors_only?).to be false
          end
        end

        it "reads what the app declared in the run that started last" do
          Dir.mktmpdir do |dir|
            expect(described_class.load(dir).declared).to be_nil

            File.write(File.join(dir, "declared.7.json"), { jobs: ["Old#perform"] }.to_json)
            File.write(File.join(dir, "declared.8.json"), { jobs: ["New#perform"] }.to_json)
            File.write(File.join(dir, "run.8.json"), { pid: 8, started_at: "2026-10-01T10:00:00Z" }.to_json)

            expect(described_class.load(dir).declared.jobs).to eq ["New#perform"]
          end
        end

        it "joins return, unwind and kwargs rows to their calls" do
          trees = reading.trees
          unlock = trees.flat_map(&:nodes).find { |node| node.method_identity == "Fx::Enrollment#unlock_next" }
          expect(unlock.return_klass).to eq "Array"

          next_after = trees.flat_map(&:nodes).select { |node| node.method_identity == "Fx::Curriculum#next_after" }
          expect(next_after.map(&:return_klass)).to include("NilClass")

          advance = trees.flat_map(&:nodes).find { |node| node.method_identity == "Fx::Scheduler#advance" }
          expect(advance.unwind.klass).to eq "NoMethodError"
          expect(advance.unwind.to_h).to include(missing: "unlock!", receiver: "NilClass")
          expect(File.basename(advance.unwind.file)).to eq "fx.rb"
          expect(advance.unwind.line).to be_positive

          book_new = trees.flat_map(&:nodes).find { |node| node.method_identity == "Fx::Book#initialize" }
          expect(book_new.kwargs.kwargs.map(&:name)).to include("weeks")
          expect(book_new.call.args.first.klass).to eq "String"
        end
      end
    end
  end
end
