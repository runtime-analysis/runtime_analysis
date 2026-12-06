# frozen_string_literal: true

require "runtime_analysis/query/index/signatures"
require "tmpdir"

module RuntimeAnalysis
  module Query
    module Index
      RSpec.describe Signatures do
        subject(:signatures) { described_class.core }

        it "says what a core method returns" do
          expect(signatures.returns("String", "downcase")).to eq ["String"]
          expect(signatures.returns("Hash", "keys")).to eq ["Array"]
        end

        it "says what a returned Array holds, when the signature does" do
          expect(signatures.returns("String", "split", arguments: 1)).to eq [["Array", ["String"]]]
          expect(signatures.returns("Integer", "digits")).to eq [["Array", ["Integer"]]]
        end

        it "finds a class method on the superclass" do
          expect(signatures.class_returns("File", "read", arguments: 1)).to eq ["String"]
        end

        it "names the receiver's own class when the method returns itself" do
          expect(signatures.returns("String", "each_char", block: true)).to eq ["String"]
        end

        it "tells a call with a block from one without" do
          expect(signatures.returns("String", "each_char")).to eq [["Enumerator", ["String"], ["String"]]]
          expect(signatures.returns("Array", "map", block: true)).to eq ["Array"]
        end

        it "picks the overload for the first argument's class when it is known" do
          expect(signatures.returns("Integer", "+", arguments: 1, first: "Float")).to eq ["Float"]
          expect(signatures.returns("Integer", "+", arguments: 1)).to include("Integer", "Float")
        end

        it "answers from every overload for a call that fits none of them" do
          expect(signatures.returns("Integer", "+", arguments: 5)).to eq signatures.returns("Integer", "+")
          expect(signatures.returns("Integer", "+")).to include("Integer", "Float")
        end

        it "finds a method on what the class inherits, and on Object for a class it has no signatures for" do
          expect(signatures.returns("String", "between?", arguments: 2)).to eq ["bool"]
          expect(signatures.returns("Vx::Lesson", "frozen?")).to eq ["bool"]
        end

        it "says nil and bool the way a recording names them" do
          expect(signatures.returns("String", "match?", arguments: 1)).to eq ["bool"]
          expect(signatures.returns("String", "upcase!")).to contain_exactly("String", "NilClass")
        end

        it "does not answer for a method whose result depends on what the object holds" do
          expect(signatures.returns("Array", "first")).to be_nil
        end

        it "does not answer for a method it has never heard of" do
          expect(signatures.returns("String", "frobnicate")).to be_nil
        end

        it "says what a class method returns" do
          expect(signatures.class_returns("Time", "now")).to eq ["Time"]
          expect(signatures.class_returns("Time", "frobnicate")).to be_nil
        end

        context "with what a project declares laid over it" do
          subject(:signatures) { described_class.core.with(declared) }

          let(:where) { [[0, 1, 1, nil, %w[self nil]], [0, 2, 2, nil, [["Array", ["self"]]]]] }
          let(:declared) do
            { "Vx::Record" => { "class_methods" => { "find" => [[0, 1, 1, nil, %w[self nil]]], "where" => where },
                                "methods" => { "save" => [[0, 0, 0, nil, ["bool"]]] },
                                "params" => { "update" => { "positional" => [["Hash"], nil, ["self"]],
                                                            "keywords" => {} } },
                                "class_params" => { "find" => { "positional" => [["Integer"]], "keywords" => {} } } },
              "Vx::Finders" => { "methods" => { "all" => [[0, 0, 0, nil, [["Array", ["self"]]]]] } },
              "Vx::Titled" => { "methods" => { "title" => [[0, 0, 0, nil, ["String"]]] } },
              "Vx::Lesson" => { "superclass" => "Vx::Record", "ancestors" => ["Vx::Titled"], "extends" => ["Vx::Finders"],
                                "methods" => { "tags" => [[0, 0, 0, nil, [["Hash", ["Symbol"], %w[String nil]]]]] },
                                "params" => { "rename" => { "positional" => [["String"]],
                                                            "keywords" => { "by" => %w[self nil] } } } },
              "String" => { "methods" => { "shout" => [[0, 0, 0, nil, ["String"]]] } } }
          end

          it "settles a constant written inside a class on the class it names, or leaves it as written" do
            expect(signatures.settled("Lesson", within: "Vx::Record")).to eq "Vx::Lesson"
            expect(signatures.settled("Integer", within: "Vx::Record")).to eq "Integer"
            expect(signatures.settled("Kernel::Nope", within: "Vx")).to eq "Kernel::Nope"
          end

          it "answers for a method the project declares, and still for the core ones" do
            expect(signatures.returns("Vx::Record", "save")).to eq ["bool"]
            expect(signatures.returns("String", "shout")).to eq ["String"]
            expect(signatures.returns("String", "downcase")).to eq ["String"]
          end

          it "follows a class to its modules, its superclass and Object, though only its parents are declared" do
            expect(signatures.returns("Vx::Lesson", "title")).to eq ["String"]
            expect(signatures.returns("Vx::Lesson", "save")).to eq ["bool"]
            expect(signatures.returns("Vx::Lesson", "frozen?")).to eq ["bool"]
          end

          it "says what an Array or a Hash holds, naming nil as a recording does" do
            expect(signatures.returns("Vx::Lesson", "tags")).to eq [["Hash", ["Symbol"], %w[String NilClass]]]
          end

          it "finds a class method on the superclass, and on a module the class extends" do
            expect(signatures.class_returns("Vx::Lesson", "find")).to eq ["Vx::Lesson", "NilClass"]
            expect(signatures.class_returns("Vx::Lesson", "all")).to eq [["Array", ["Vx::Lesson"]]]
          end

          it "picks a class method's overload by what the call passes" do
            expect(signatures.class_returns("Vx::Lesson", "where", arguments: 2)).to eq [["Array", ["Vx::Lesson"]]]
          end

          it "says what a method's parameters are declared to take" do
            expect(signatures.parameters("Vx::Lesson", "rename"))
              .to eq("positional" => [["String"]], "keywords" => { "by" => ["Vx::Lesson", "NilClass"] })
            expect(signatures.parameters("Vx::Lesson", "save")).to be_nil
          end

          it "finds the parameters of a method the class inherits, with self as the class asked about" do
            expect(signatures.parameters("Vx::Lesson", "update"))
              .to eq("positional" => [["Hash"], nil, ["Vx::Lesson"]], "keywords" => {})
          end

          it "finds a class method's parameters apart from an instance method's" do
            expect(signatures.parameters("Vx::Lesson", "find", class_method: true))
              .to eq("positional" => [["Integer"]], "keywords" => {})
            expect(signatures.parameters("Vx::Lesson", "find")).to be_nil
          end
        end

        context "with a project's declarations alone" do
          subject(:signatures) { described_class.new(declared, {}) }

          let(:declared) do
            { "Vx::Lesson" => { "methods" => { "title" => [[0, 0, 0, nil, ["String"]]] } },
              "String" => { "methods" => {} } }
          end

          it "names the classes it has signatures for" do
            expect(signatures.names).to eq %w[Vx::Lesson String]
            expect(%w[Vx::Lesson Vx::Badge].map { |name| signatures.include?(name) }).to eq [true, false]
          end

          it "answers for nothing but what was declared, on a class it knows or one it does not" do
            expect(signatures.returns("Vx::Lesson", "title")).to eq ["String"]
            expect(signatures.returns("String", "squish")).to be_nil
            expect(signatures.returns("Vx::Unknown", "title")).to be_nil
            expect(signatures.class_returns("Vx::Unknown", "find")).to be_nil
            expect(signatures.parameters("Vx::Unknown", "find")).to be_nil
          end

          it "still adds nothing of ActiveSupport's once more is laid over it" do
            over = signatures.with("Vx::Badge" => { "methods" => {} })

            expect(over.returns("String", "squish")).to be_nil
            expect(over.names).to eq %w[Vx::Lesson String Vx::Badge]
          end
        end

        it "knows the common ActiveSupport additions" do
          expect(signatures.returns("String", "camelize")).to eq ["String"]
          expect(signatures.returns("Integer", "days")).to eq ["ActiveSupport::Duration"]
          expect(signatures.returns("Vx::Lesson", "presence")).to eq ["Vx::Lesson", "NilClass"]
        end

        it "reads what a project declares in the directories it is told hold its code" do
          Dir.mktmpdir do |root|
            FileUtils.mkdir_p(File.join(root, "src"))
            File.write(File.join(root, "src/lesson.rb"),
                       "class Lesson\n  sig { returns(String) }\n  def title; end\nend")
            in_src = described_class.declared_in(root, code: %w[src]).signatures
            in_app = described_class.declared_in(root).signatures

            expect(in_src.returns("Lesson", "title")).to eq ["String"]
            expect(in_app.returns("Lesson", "title")).to be_nil
          end
        end

        it "tells a Sorbet signature from any other call" do
          signed, other = RubyParsing.tree_of("sig { void }\nsig\n").statements.body

          expect(described_class.sig?(signed)).to be true
          expect(described_class.sig?(other)).to be false
        end
      end
    end
  end
end
