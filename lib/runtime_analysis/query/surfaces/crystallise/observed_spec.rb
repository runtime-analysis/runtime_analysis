# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"
require "runtime_analysis/query"
require "runtime_analysis/query/surfaces/crystallise/observed"
require "runtime_analysis/query/surfaces/crystallise/sig_text"
require "runtime_analysis/query/surfaces/crystallise/rbs_member"
require "support/synthetic_graph"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        RSpec.describe Observed, mutant_expression: %w[RuntimeAnalysis::Query::Surfaces::Crystallise::Observed*
                                                       RuntimeAnalysis::Query::Surfaces::Crystallise::SigText*] do
          let(:project) { Project.new(RecordedValues.root) }
          let(:graph) { Index.named(Index.load(RecordedValues.dir), project) }
          let(:shapes) { Index.shapes(graph, classes_only: true) }
          let(:nowhere) { Lexical.new([], []) }

          def observed(identity, written = nil)
            method = graph.static.method(identity)
            text = written || File.readlines(File.join(project.root, method.file))[method.line - 1]
            definition = RubyParsing.tree_of(text).statements.body.first
            described_class.new(method, RubyParsing.definition?(definition) ? definition : nil, graph, shapes)
          end

          def sig(identity, written = nil) = sig_text(identity, written).lines
          def sig_text(identity, written = nil) = SigText.new(observed(identity, written), nowhere)
          def member(identity, written = nil) = RbsMember.new(observed(identity, written), nowhere).to_s

          def called(call, seen = Seen)
            ran = Index.synthetic.build(files: {}, calls: [call])
            described_class.new(ran.method(call[:to]), nil, ran, Index.shapes(ran), seen)
          end

          it "knows whether a run called the method" do
            expect(observed("Vx::Planner#plan")).to be_seen
            expect(observed("Vx::Event#respond_to_missing?")).not_to be_seen
          end

          it "writes each parameter with the class it was given, and what the method returned" do
            expect(sig("Vx::Planner#announce"))
              .to eq ["sig { params(text: String, lesson: Vx::Lesson).returns(String) }"]
            expect(member("Vx::Planner#announce")).to eq "def announce: (String text, Vx::Lesson lesson) -> String"
          end

          it "writes a result that was sometimes nil, and an Array with what it held" do
            expect(sig("Vx::Planner#plan")).to eq ["sig { params(title: String).returns(T.nilable(String)) }"]
            expect(member("Vx::Catalog#find")).to eq "def find: (String title) -> Vx::Lesson?"
            expect(sig("Vx::Planner#titles")).to eq ["sig { returns(T::Array[String]) }"]
            expect(member("Vx::Catalog#all")).to eq "def all: () -> Array[Vx::Lesson]"
          end

          it "says initialize returns nothing" do
            expect(sig("Vx::Lesson#initialize")).to eq ["sig { params(title: String, minutes: Integer).void }"]
            expect(member("Vx::Lesson#initialize")).to eq "def initialize: (String title, Integer minutes) -> void"
          end

          it "writes a method an attr_reader made, which has no parameters" do
            expect(member("Vx::Lesson#title")).to eq "def title: () -> String"
          end

          context "with every kind of parameter" do
            let(:written) do
              "def announce(text, lesson = nil, *rest, last, key:, quiet: false, **options, &block); end"
            end

            it "writes them all for Sorbet, which takes no sig that leaves one out" do
              expect(sig("Vx::Planner#announce", written)).to eq [
                "sig do",
                "  params(",
                "    text: String,",
                "    lesson: Vx::Lesson,",
                "    rest: T.untyped,",
                "    last: T.untyped,",
                "    key: T.untyped,",
                "    quiet: T.untyped,",
                "    options: T.untyped,",
                "    block: T.untyped",
                "  ).returns(String)",
                "end"
              ]
            end

            it "writes them all for RBS, each in its own form" do
              expect(member("Vx::Planner#announce", written)).to eq(
                "def announce: (String text, ?Vx::Lesson lesson, *untyped rest, untyped last, key: untyped, " \
                "?quiet: untyped, **untyped options) ?{ (*untyped) -> untyped } -> String"
              )
            end
          end

          context "with a parameter that has no name" do
            let(:written) { "def announce(text, *, **, &); end" }

            it "cannot be written as a sig, which names every parameter" do
              expect(observed("Vx::Planner#announce", written)).not_to be_named
            end

            it "is written in RBS without the names" do
              expect(member("Vx::Planner#announce", written))
                .to eq "def announce: (String text, *untyped, **untyped) ?{ (*untyped) -> untyped } -> String"
            end
          end

          context "with arguments it forwards" do
            let(:written) { "def announce(text, ...); end" }

            it "cannot be written as a sig" do
              expect(observed("Vx::Planner#announce", written)).not_to be_named
            end

            it "is written in RBS as any arguments and any block" do
              expect(member("Vx::Planner#announce", written))
                .to eq "def announce: (String text, *untyped, **untyped) ?{ (*untyped) -> untyped } -> String"
            end
          end

          it "writes nothing for the keywords a method refuses with **nil" do
            written = "def announce(text, **nil); end"

            expect(sig("Vx::Planner#announce", written)).to eq ["sig { params(text: String).returns(String) }"]
            expect(member("Vx::Planner#announce", written)).to eq "def announce: (String text) -> String"
          end

          context "with a parameter it takes apart" do
            let(:written) { "def announce((text, more), lesson); end" }

            it "cannot be written as a sig, which names every parameter" do
              expect(observed("Vx::Planner#announce", written)).not_to be_named
            end

            it "is written in RBS by what was given in its place" do
              expect(member("Vx::Planner#announce", written))
                .to eq "def announce: (String, Vx::Lesson lesson) -> String"
            end
          end

          it "writes the value a method an attr_writer made was given" do
            Dir.mktmpdir do |root|
              FileUtils.mkdir_p(File.join(root, "app"))
              File.write(File.join(root, "app/lesson.rb"), "class Lesson\n  attr_writer :title\nend\n")
              method = Index.static(Project.new(root)).method("Lesson#title=")
              calls = [{ from: "Planner#rename", to: "Lesson#title=", args: %w[String], returns: "String" }]
              ran = Index.synthetic.build(files: {}, calls: calls)

              written = RbsMember.new(described_class.new(method, nil, ran, Index.shapes(ran)), nowhere).to_s

              expect(written).to eq "def title=: (String value) -> String"
            end
          end

          it "spreads a sig with no parameters over lines when it is too long for one" do
            lines = sig_text("Vx::Planner#titles").lines(20)

            expect(lines).to eq ["sig do", "  returns(T::Array[String])", "end"]
          end

          it "keeps a sig on one line when it fills the room exactly" do
            one = "sig { returns(T::Array[String]) }"

            expect(sig_text("Vx::Planner#titles").lines(one.size)).to eq [one]
          end

          it "writes each class by the name it has where the sig goes" do
            inside_vx = Lexical.new(["Vx"], [])

            expect(SigText.new(observed("Vx::Planner#announce"), inside_vx).lines)
              .to eq ["sig { params(text: String, lesson: Lesson).returns(String) }"]
          end

          it "can be written as a sig when every parameter has a name" do
            expect(observed("Vx::Planner#announce")).to be_named
          end

          it "takes initialize to return nothing only when it is an instance's" do
            expect(called({ from: "Planner#plan", to: "Lesson#initialize" })).to be_initializer
            expect(called({ from: "Planner#plan", to: "Lesson.initialize" })).not_to be_initializer
          end

          it "takes the value an attr_writer's method was given from its first argument" do
            written = called({ from: "Planner#rename", to: "Lesson#title=", args: %w[String Integer] })

            expect(written.parameters.map(&:to_a)).to eq [[:value, :required, ["String"]]]
          end

          it "names a class as an enforced signature must when it is told the signature is enforced" do
            call = { from: "Planner#plan", to: "Catalog#all", returns: "Lesson::ActiveRecord_Relation" }

            expect(called(call).result).to eq ["Lesson::ActiveRecord_Relation"]
            expect(called(call, Seen.enforced).result).to eq ["ActiveRecord::Relation"]
          end

          context "with keywords a run passed" do
            let(:project) { Project.new(File.dirname(RecordedFixture.dir)) }
            let(:graph) { Index.named(Index.load(RecordedFixture.dir), project) }

            it "writes each keyword with the class it was given, the optional ones too" do
              expect(sig("Fx::Book#initialize"))
                .to eq ["sig { params(title: String, weeks: Integer, unlocked: T::Boolean).void }"]
            end
          end

          it "knows a method yields from a yield anywhere in its own body" do
            direct = observed("Vx::Planner#announce", "def announce(text, lesson) = yield(text)")
            nested = observed("Vx::Planner#announce",
                              "def announce(text, lesson); [text].each { |one| yield one }; end")

            expect([direct.yields?, nested.yields?]).to eq [true, true]
          end

          it "knows a method does not yield when only a method defined inside it does, or nothing does" do
            inner = observed("Vx::Planner#announce", "def announce(text, lesson); def later; yield; end; end")
            plain = observed("Vx::Planner#announce", "def announce(text, lesson); text.upcase; end")
            empty = observed("Vx::Planner#announce", "def announce(text, lesson); end")

            expect([inner.yields?, plain.yields?, empty.yields?]).to eq [false, false, false]
            expect(called({ from: "Planner#plan", to: "Lesson#title" }).yields?).to be false
          end

          it "marks a private method and a class method in RBS" do
            private_method = observed("Vx::Planner#announce")
            allow(private_method.method).to receive_messages(visibility: :private, class_method: true)

            expect(RbsMember.new(private_method, nowhere).to_s)
              .to eq "private def self.announce: (String text, Vx::Lesson lesson) -> String"
          end
        end
      end
    end
  end
end
