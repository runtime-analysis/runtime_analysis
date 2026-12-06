# frozen_string_literal: true

require "runtime_analysis/query/index/signatures"
require "runtime_analysis/query/index/signatures/rbs/project"
require "runtime_analysis/query/index/signatures/written"
require "tmpdir"
require "yaml"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          RSpec.describe Project, mutant_expression: %w[
            RuntimeAnalysis::Query::Index::Signatures::Rbs::Project* RuntimeAnalysis::Query::Index::Signatures::Rbs::Entry*
            RuntimeAnalysis::Query::Index::Signatures::Rbs::Types* RuntimeAnalysis::Query::Index::Signatures::Rbs::Overload*
          ] do
            around do |example|
              Dir.mktmpdir do |dir|
                @root = dir
                example.run
              end
            end

            def write(path, text)
              file = File.join(@root, path)
              FileUtils.mkdir_p(File.dirname(file))
              File.write(file, text)
            end

            before do
              write("sig/school.rbs", <<~RBS)
                module School
                  class Record
                    def self.find: (Integer id) -> instance?
                    def save: () -> bool
                  end

                  module Titled
                    def title: () -> String
                  end

                  module Finders
                    def all: () -> Array[instance]
                  end

                  class Lesson < Record
                    include Titled
                    extend Finders

                    attr_reader minutes: Integer
                    def initialize: (String title, ?Integer minutes, ?tags: Array[String]) -> void
                    def prerequisites: () -> Array[Lesson]
                    def by_tag: () -> Hash[Symbol, Lesson?]
                    def anything: () -> untyped
                    def kind: () -> singleton(Record)
                  end
                end

                class String
                  def shout: () -> String
                end
              RBS
            end

            subject(:declared) do
              table = described_class.table(@root)
              Signatures.core.with(Written.resolved(table, Signatures.core.names | table.keys | ["Half::Undeclared"]))
            end

            it "reads what a method returns, with what an Array or a Hash holds" do
              expect(declared.returns("School::Lesson", "minutes")).to eq ["Integer"]
              expect(declared.returns("School::Lesson", "prerequisites")).to eq [["Array", ["School::Lesson"]]]
              expect(declared.returns("School::Lesson", "by_tag"))
                .to eq [["Hash", ["Symbol"], ["School::Lesson", "NilClass"]]]
            end

            it "follows the superclass and the modules a class names" do
              expect(declared.returns("School::Lesson", "save")).to eq ["bool"]
              expect(declared.returns("School::Lesson", "title")).to eq ["String"]
            end

            it "reads a class method, on the class, its superclass and a module it extends" do
              expect(declared.class_returns("School::Lesson", "find", arguments: 1))
                .to contain_exactly("School::Lesson", "NilClass")
              expect(declared.class_returns("School::Lesson", "all")).to eq [["Array", ["School::Lesson"]]]
            end

            it "reads a class that is itself the value" do
              expect(declared.returns("School::Lesson", "kind")).to eq [["Class", ["School::Record"]]]
            end

            it "says nothing of an untyped result" do
              expect(declared.returns("School::Lesson", "anything")).to be_nil
            end

            it "reads what each parameter takes, by position and by name" do
              expect(declared.parameters("School::Lesson", "initialize"))
                .to eq("positional" => [["String"], ["Integer"]], "keywords" => { "tags" => [["Array", ["String"]]] })
            end

            it "adds to a core class the project opens again" do
              expect(declared.returns("String", "shout")).to eq ["String"]
              expect(declared.returns("String", "downcase")).to eq ["String"]
            end
            it "has the classes the project's signatures declare in order of name, and none that RBS brings with it" do
              own = %w[School School::Finders School::Lesson School::Record School::Titled String]

              expect(described_class.table(@root).keys).to eq own
            end

            it "reads a class's declarations as rbs 3 keeps them, each one wrapped" do
              declarations = described_class.environment(Pathname(@root)).class_decls
              string = declarations.find { |name, _| name.to_s == "::String" }
              added = described_class.own(string.last)
              wrapped = Struct.new(:decls).new(added.map { |each| Struct.new(:decl).new(each) })

              expect(added.map { |each| each.members.map(&:name) }).to eq [[:shout]]
              expect(described_class.own(wrapped)).to eq added
            end

            it "reads a class whose signatures name classes RBS has no declaration for" do
              write("sig/partial.rbs", <<~RBS)
                module Half
                  class Partial < Unwritten::Base
                    include Missing
                    def lesson: (Undeclared from) -> Array[Undeclared]
                    def self.build: () -> Partial
                  end
                end
              RBS

              expect(declared.class_returns("Half::Partial", "build")).to eq ["Half::Partial"]
              expect(described_class.table(@root).dig("Half::Partial", "superclass")).to eq "Half::Partial|Unwritten::Base"
            end

            it "keeps where an undeclared class was written, so the name is settled with the project's other classes" do
              write("sig/partial.rbs", <<~RBS)
                module Half
                  class Partial
                    def lesson: (Undeclared from) -> Array[Undeclared]
                  end
                end
              RBS

              expect(declared.returns("Half::Partial", "lesson")).to eq [["Array", ["Half::Undeclared"]]]
              expect(declared.parameters("Half::Partial", "lesson"))
                .to eq("positional" => [["Half::Undeclared"]], "keywords" => {})
            end

            it "reads an attribute, an alias and a method of both the class and its instances" do
              write("sig/more.rbs", <<~RBS)
                class More
                  attr_accessor count: Integer
                  attr_reader self.limit: Integer
                  alias length size
                  def size: () -> Integer
                  def self?.parse: (String text) -> More
                end
              RBS

              expect(declared.returns("More", "count")).to eq ["Integer"]
              expect(declared.returns("More", "count=", arguments: 1)).to eq ["Integer"]
              expect(described_class.table(@root).dig("More", "methods")).to include(
                "count" => [[0, 0, 0, nil, ["Integer"]]], "count=" => [[0, 1, 1, nil, ["Integer"]]]
              )
              expect(declared.class_returns("More", "limit")).to eq ["Integer"]
              expect(declared.returns("More", "length")).to eq ["Integer"]
              expect([declared.returns("More", "parse", arguments: 1), declared.class_returns("More", "parse")])
                .to eq [["More"], ["More"]]
            end

            it "names the modules a class includes and extends, the one named last first" do
              write("sig/more.rbs", <<~RBS)
                module Walks
                end

                module Talks
                end

                class More
                  include Walks
                  include Talks
                  extend Walks
                  extend Talks
                end
              RBS

              expect(described_class.table(@root).fetch("More"))
                .to include("ancestors" => %w[Talks Walks], "extends" => %w[Talks Walks])
            end

            it "has overloads that come to the same thing once, and no result when one overload has none" do
              write("sig/more.rbs", <<~RBS)
                class More
                  def pad: (Integer) -> String
                         | (Integer, ?fill: String) -> String
                  def mixed: () -> String
                           | (Integer) -> untyped
                  def loose: (?) -> String
                end
              RBS

              expect(described_class.table(@root).fetch("More")).to include(
                "methods" => { "pad" => [[0, 1, 1, "Integer", ["String"]]] },
                "params" => { "pad" => { "positional" => [["Integer"]], "keywords" => {} } }
              )
            end

            it "counts the arguments each overload takes, fewest and most, with no most for a rest" do
              write("sig/more.rbs", <<~RBS)
                class More
                  def cut: (Integer from, ?Integer upto) -> String
                  def join: (*String parts) -> String
                  def wrap: (String left, *String, String right) -> String
                  def around: (?Integer pad, String text) -> String
                end
              RBS

              expect(described_class.table(@root).dig("More", "methods")).to eq(
                "cut" => [[0, 1, 2, "Integer", ["String"]]], "join" => [[0, 0, -1, nil, ["String"]]],
                "wrap" => [[0, 2, -1, "String", ["String"]]], "around" => [[0, 1, 2, nil, ["String"]]]
              )
            end

            it "names the first argument's class when it can only be one" do
              write("sig/more.rbs", <<~RBS)
                class More
                  def one: (Integer) -> String
                  def holder: (Array[String]) -> String
                  def either: (String | Symbol) -> String
                  def anything: (untyped) -> String
                end
              RBS

              expect(described_class.table(@root).dig("More", "methods").transform_values { |rows| rows.first[3] })
                .to eq("one" => "Integer", "holder" => "Array", "either" => nil, "anything" => nil)
            end

            it "has a method's parameters when a class name can stand for any of them" do
              write("sig/more.rbs", <<~RBS)
                class More
                  def make: (String title, untyped body, by: String, ?tags: Array[String], ?extra: untyped) -> void
                  def named: (by: String) -> void
                  def loose: (untyped body, ?extra: untyped) -> void
                end
              RBS

              expect(described_class.table(@root).dig("More", "params")).to eq(
                "make" => { "positional" => [["String"], nil],
                            "keywords" => { "by" => ["String"], "tags" => [["Array", ["String"]]] } },
                "named" => { "positional" => [], "keywords" => { "by" => ["String"] } }
              )
            end

            it "writes the classes a result may be in order of name, each once, with what each holds" do
              write("sig/more.rbs", <<~RBS)
                class More
                  def label: () -> (Symbol | String)
                  def state: () -> (:ok | :failed)
                  def found: () -> (Symbol | Array[String])
                end
              RBS

              expect(described_class.table(@root).dig("More", "methods").transform_values { |rows| rows.first.last })
                .to eq("label" => %w[String Symbol], "state" => ["Symbol"],
                       "found" => ["Symbol", ["Array", ["String"]]])
            end

            it "writes a name RBS has a declaration for in full, wherever it was written" do
              expect(described_class.table(@root).fetch("School::Lesson")).to include(
                "superclass" => "School::Record", "ancestors" => ["School::Titled"], "extends" => ["School::Finders"],
                "methods" => include("prerequisites" => [[0, 0, 0, nil, [["Array", ["School::Lesson"]]]]])
              )
            end

            it "follows a type alias that names itself four deep, and says nothing of one never declared" do
              write("sig/more.rbs", <<~RBS)
                type tree = Array[tree] | String
                type link = Array[link]?

                class More
                  def tree: () -> tree
                  def link: () -> link
                  def lost: () -> missing
                end
              RBS
              link = [["Array", [["Array", [["Array", %w[Array nil]], "nil"]], "nil"]], "nil"]
              tree = ["String", ["Array", [["Array", [["Array", %w[Array String]], "String"]], "String"]]]

              expect(described_class.table(@root).dig("More", "methods").transform_values { |rows| rows.first.last })
                .to eq("link" => link, "tree" => tree)
            end

            it "says nothing of an untyped attribute, an interface, or an alias of a method it has no result for" do
              write("sig/more.rbs", <<~RBS)
                interface _Walk
                  def walk: () -> void
                end

                class More
                  include _Walk
                  extend _Walk
                  attr_accessor anything: untyped
                  alias length size
                  def title: () -> String
                end
              RBS

              expect(described_class.table(@root).fetch("More")).to include(
                "ancestors" => [], "extends" => [], "methods" => { "title" => [[0, 0, 0, nil, ["String"]]] }
              )
            end

            it "reads a literal as its class, and a type alias as what it stands for" do
              write("sig/more.rbs", <<~RBS)
                type name = String | Symbol

                class More
                  def status: () -> :ok
                  def count: () -> 1
                  def done: () -> true
                  def label: () -> name
                end
              RBS

              expect(%w[status count done].map { |name| declared.returns("More", name) })
                .to eq [["Symbol"], ["Integer"], ["bool"]]
              expect(declared.returns("More", "label")).to contain_exactly("String", "Symbol")
            end

            it "says nothing of a result that is untyped in part" do
              write("sig/more.rbs", <<~RBS)
                class More
                  def maybe: () -> untyped?
                  def either: () -> (String | untyped)
                end
              RBS

              expect(declared.returns("More", "maybe")).to be_nil
              expect(declared.returns("More", "either")).to be_nil
            end

            it "follows an alias of an alias four deep, and no further" do
              write("sig/more.rbs", <<~RBS)
                type one = two
                type two = three
                type three = four
                type four = String
                type zero = one

                class More
                  def near: () -> one
                  def far: () -> zero
                end
              RBS

              expect(declared.returns("More", "near")).to eq ["String"]
              expect(declared.returns("More", "far")).to be_nil
            end

            it "tells an overload that must have a block from one that may, and reads no parameters from (?)" do
              write("sig/more.rbs", <<~RBS)
                class More
                  def pick: () ?{ (String) -> void } -> Integer
                          | () { (String) -> void } -> String
                  def loose: (?) -> String
                end
              RBS

              expect(declared.returns("More", "pick")).to eq ["Integer"]
              expect(declared.returns("More", "pick", block: true)).to eq ["String"]
              expect(declared.parameters("More", "loose")).to be_nil
            end

            context "with a collection of the gems' signatures" do
              def lock(gem)
                source = { "type" => "local", "path" => "vendor/rbs" }
                write("rbs_collection.lock.yaml", YAML.dump("path" => ".gem_rbs_collection", "gems" => [
                                                              { "name" => gem, "version" => "1.0", "source" => source }
                                                            ]))
                write("vendor/rbs/#{gem}/1.0/#{gem}.rbs", "class Fetched\n  def title: () -> String\nend\n")
              end

              def install(gem)
                linked = File.join(@root, ".gem_rbs_collection", gem)
                FileUtils.mkdir_p(linked)
                File.symlink(File.join(@root, "vendor/rbs", gem, "1.0"), File.join(linked, "1.0"))
              end

              it "reads the signatures it fetched, for a project with none of its own" do
                @root = File.join(@root, "gems_only")
                lock("lessons")
                install("lessons")

                expect(described_class.table(@root).keys).to eq ["Fetched"]
              end

              it "reads the project's own signatures when the collection was locked and never installed" do
                lock("lessons")

                expect { expect(described_class.table(@root).keys).to include("School::Lesson") }
                  .not_to output.to_stderr
                expect(described_class.table(@root).keys).not_to include("Fetched")
              end
            end
          end
        end
      end
    end
  end
end
