# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "runtime_analysis/query/index/source_named_graph"
require "runtime_analysis/query/project"
require "support/synthetic_graph"

module RuntimeAnalysis
  module Query
    module Index
      RSpec.describe SourceNamedGraph do
        let(:recorded) do
          SyntheticGraph.build(
            files: { "Rooms::Open" => "app/models/room.rb", "Rooms::Closed" => "app/models/room.rb" },
            calls: [{ from: "Message#deliver", to: "Rooms::Open#receive", count: 2 },
                    { from: "Webhook#reply", to: "Rooms::Closed#receive", count: 3 },
                    { from: "Rooms::Open#receive", to: "Room::Pusher#push" },
                    { from: "Message#deliver", to: "Rooms::Open#close" },
                    { from: "Bot#reply", to: "Room#receive", count: 4 }]
          )
        end

        let(:declared) do
          { "Room#receive" => source_method("Room", "receive"), "Room#close" => source_method("Room", "close"),
            "Room#archive" => source_method("Room", "archive", 9) }
        end

        let(:static) { instance_double(Static) }

        subject(:graph) { described_class.new(recorded, SyntheticGraph.project, static: static) }

        before { allow(static).to receive(:method) { |identity| declared[identity] } }

        def source_method(klass, name, line = 3)
          Static.method_entry(identity: "#{klass}##{name}", klass: klass, name: name, class_method: false,
                              file: "app/models/room.rb", line: line)
        end

        it "answers for a recorded name as the recording does" do
          expect(graph.nodes_of("Rooms::Closed#receive").size).to eq 3
          expect(graph.method("Rooms::Closed#receive")).to eq recorded.method("Rooms::Closed#receive")
          expect(graph.trees).to eq recorded.trees
        end

        it "answers for a source name with the calls of every recorded method defined there" do
          expect(graph.nodes_of("Room#receive").map(&:method_identity).tally)
            .to eq("Rooms::Open#receive" => 3, "Rooms::Closed#receive" => 3, "Room#receive" => 4)
        end

        it "answers for a receiver's name with that receiver's calls alone" do
          expect(graph.nodes_of("Rooms::Open#receive").size).to eq 3
        end

        it "describes a source name as the source declares it, where the recording found it" do
          method = graph.method("Room#receive")

          expect(method.identity).to eq "Room#receive"
          expect(method.klass).to eq "Room"
          expect(method.location).to eq "/proj/app/models/room.rb:3"
        end

        it "describes a name only the source has by the method recorded where it is declared" do
          expect(graph.method("Room#close")).to eq Graph.method_entry(
            identity: "Room#close", klass: "Room", name: "close", class_method: false,
            file: "/proj/app/models/room.rb", line: 3
          )
          expect(graph.nodes_of("Room#close").map(&:method_identity)).to eq ["Rooms::Open#close"]
        end

        it "pools the callers and callees of a source name" do
          expect(graph.callers_of("Room#receive").transform_values(&:count))
            .to include("Message#deliver" => 2, "Webhook#reply" => 3, "Bot#reply" => 4)
          expect(graph.callees_of("Room#receive").keys).to eq ["Room::Pusher#push"]
        end

        it "knows nothing of a method the source declares and no run called" do
          expect(graph.method("Room#archive")).to be_nil
          expect(graph.nodes_of("Room#archive")).to eq []
        end

        it "knows nothing of a name neither the recording nor the source has" do
          expect(graph.method("Room#gone")).to be_nil
          expect(graph.nodes_of("Room#gone")).to eq []
        end

        it "leaves the source unread for the untraced caller, which no source declares" do
          expect(graph.method("#{MAIN}##{MAIN}")).to be_nil
          expect(graph.nodes_of("#{MAIN}##{MAIN}")).to eq []
          expect(static).not_to have_received(:method)
        end

        it "lists the methods as the recording names them" do
          expect(graph.methods.map(&:identity)).to include("Rooms::Open#receive", "Room#receive")
          expect(graph.methods.map(&:identity)).not_to include("Room#archive")
        end

        it "is not wrapped a second time" do
          expect(described_class.over(graph, SyntheticGraph.project)).to equal graph
          expect(described_class.over(recorded, SyntheticGraph.project)).to be_a described_class
        end

        context "over a project on disk" do
          let(:root) { Dir.mktmpdir("ra-named") }
          let(:project) { Project.new(root) }
          let(:on_disk) do
            SyntheticGraph.build(root: root, files: { "Rooms::Open" => "app/models/room.rb" },
                                 calls: [{ from: "Message#deliver", to: "Rooms::Open#receive", count: 2 }])
          end

          before do
            sources = { "app/models/room.rb" => "class Room\n  sig { returns(String) }\n  def receive; end\nend\n",
                        "engine/desk.rb" => "class Desk\n  sig { returns(Integer) }\n  def open; end\nend\n" }
            sources.each do |file, text|
              FileUtils.mkdir_p(File.dirname(File.join(root, file)))
              File.write(File.join(root, file), text)
            end
          end

          after { FileUtils.rm_rf(root) }

          it "reads the project's source for the names it declares" do
            named = described_class.over(on_disk, project)

            expect(named.nodes_of("Room#receive").size).to eq 2
            expect(named.static.method("Room#receive").line).to eq 3
          end

          it "looks a call up in the project's declarations laid over the core ones, or in the project's alone" do
            named = described_class.new(on_disk, project)

            expect([named.signatures.returns("Room", "receive"), named.signatures.returns("String", "upcase")])
              .to eq [["String"], ["String"]]
            expect([named.declarations.returns("Room", "receive"), named.declarations.returns("String", "upcase")])
              .to eq [["String"], nil]
          end

          it "reads the declarations from the directories its source is read from" do
            named = described_class.new(on_disk, project, static: Static.new(project, code_dirs: ["engine"]))

            expect([named.signatures.returns("Desk", "open"), named.signatures.returns("Room", "receive")])
              .to eq [["Integer"], nil]
          end

          it "takes the declared types it is given" do
            given = Signatures.declared_in(root, code: ["engine"])

            expect(described_class.new(on_disk, project, declared: given).declarations).to equal given.declarations
          end
        end
      end
    end
  end
end
