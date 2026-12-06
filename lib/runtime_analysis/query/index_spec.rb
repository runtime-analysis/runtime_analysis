# frozen_string_literal: true

require "fileutils"
require "runtime_analysis/query/index"
require "runtime_analysis/query/project"
require "support/recorded_fixture"
require "support/written_project"

module RuntimeAnalysis
  module Query
    RSpec.describe Index do
      let(:root) do
        WrittenProject.root("app/k.rb" => "class K\n  sig { returns(Tally) }\n  def a = Tally.new\nend\n",
                            "recording/query_parameters.json" => rows.map { |row| "#{row.to_json}\n" }.join)
      end
      let(:rows) do
        [[0, 1, "K"], [0, 2, "k.rb"], [0, 3, "a"], [0, 4, "(main)"],
         [1, "7-1", 1, 2, 1, 4, false, 4, 2, 1, 1, false, 3, 2, 5]]
      end
      let(:dir) { File.join(root, "recording") }
      let(:project) { Project.new(root) }
      let(:graph) { described_class.load(dir) }

      after { FileUtils.rm_rf(root) }

      it "loads the graph of a recording" do
        expect(graph.method("K#a").identity).to eq "K#a"
      end

      it "hands out a cache that keeps a recording's graph while its files are unchanged" do
        cache = described_class.cache

        expect(cache.load(dir).method("K#a").identity).to eq "K#a"
        expect(cache.load(dir)).to be(cache.load(dir))
        expect(described_class.cache.load(dir)).not_to be(cache.load(dir))
      end

      it "names a graph by the project's source, reading the declarations itself unless given them" do
        declared = described_class.declared(root)
        named = described_class.named(graph, project)

        expect(named.method("K#a").identity).to eq "K#a"
        expect(named.static.method("K#a").line).to eq 3
        expect(named.declarations).not_to be(declared.declarations)
        expect(described_class.named(graph, project, declared: declared).declarations).to be(declared.declarations)
      end

      it "wraps a graph each time it is asked to name one, unless asked for the graph as a named one" do
        named = described_class.named(graph, project)

        expect(described_class.named(named, project)).not_to be(named)
        expect(described_class.as_named(named, project)).to be(named)
        expect(described_class.as_named(graph, project).static.method("K#a").line).to eq 3
      end

      it "reads what a project's files declare" do
        expect(described_class.declared(root).declarations.returns("K", "a")).to eq ["Tally"]
      end

      it "reads a project's source without a recording" do
        expect(described_class.static(project).method("K#a").file).to eq "app/k.rb"
      end

      it "reads the methods of a file's text, and which of them carry a sig" do
        source = described_class.source("class K\n  sig { void }\n  def a; end\n\n  def b; end\nend\n")
        signed = source.methods.select { |method| source.signed?(source.definition(method)) }

        expect(signed.map(&:identity)).to eq ["K#a"]
      end

      it "builds the shape of a value from what was seen of it" do
        shape = described_class.shape(classes: { "Integer" => 3 }, spec_calls: 2, run_calls: 1)

        expect(shape.class_names).to eq ["Integer"]
        expect(shape.calls).to eq 3
      end

      describe "the shapes of a recording's values" do
        let(:recorded) { described_class.load(RecordedFixture.dir) }

        it "carry the messages each value was sent" do
          shape = described_class.shapes(recorded).return_shape("Fx::Enrollment#curriculum")

          expect(shape.classes).to eq("Fx::Curriculum" => 9)
          expect(shape.messages).not_to be_empty
        end

        it "leave the messages out when asked for classes alone" do
          shape = described_class.shapes(recorded, classes_only: true).return_shape("Fx::Enrollment#curriculum")

          expect(shape.classes).to eq("Fx::Curriculum" => 9)
          expect(shape.messages).to be_empty
        end
      end

      it "lists the segment files a recorder wrote, each thread's in the order written" do
        names = %w[query_parameters.json.7.1.10 query_parameters.json.7.1.2 notes.txt]
        names.each { |name| File.write(File.join(dir, name), "") }

        expect(described_class.segments(dir)).to eq(names.first(2).reverse.map { |name| File.join(dir, name) })
      end
    end
  end
end
