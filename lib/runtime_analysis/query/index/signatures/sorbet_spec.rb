# frozen_string_literal: true

require "runtime_analysis/query/index/signatures"
require "runtime_analysis/query/index/signatures/sorbet"
require "runtime_analysis/query/index/signatures/written"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        RSpec.describe Sorbet do
          def signatures(text)
            table = described_class.read(text)
            Signatures.core.with(Written.resolved(table, Signatures.core.names | table.keys))
          end

          def table(text)
            read = described_class.read(text)
            Written.resolved(read, read.keys)
          end

          def reader(type) = [[0, 0, 0, nil, type]]

          subject(:declared) { signatures(<<~RUBY) }
            module School
              class Record
                extend T::Sig

                sig { params(id: Integer).returns(T.nilable(T.attached_class)) }
                def self.find(id); end

                sig { returns(T::Boolean) }
                def save = true
              end

              module Titled
                sig { returns(String) }
                attr_reader :title
              end

              class Lesson < Record
                include Titled

                sig { params(title: String, minutes: Integer, tags: T::Array[String]).void }
                def initialize(title, minutes = 30, tags: [])
                end

                sig { returns(T::Array[Lesson]) }
                def prerequisites = []

                sig { returns(T::Hash[Symbol, T.nilable(::School::Lesson)]) }
                def by_tag = {}

                sig { params(kind: T.class_of(Lesson)).returns(T.class_of(Record)) }
                def self.kind_of(kind) = Record

                sig { params(other: T.any(Lesson, String), strict: T::Boolean).returns(T.untyped) }
                def compare(other, strict: false); end

                sig { override.params(blk: T.proc.params(arg0: Lesson).void).returns(T.self_type) }
                private def each_part(&blk) = self

                def unsigned = 1

                class << self
                  sig { returns(Integer) }
                  def count = 0
                end
              end

              class Enrolment < T::Struct
                const :lesson, Lesson
                prop :grade, T.nilable(Integer)
              end
            end
          RUBY

          it "reads what a method returns from the sig above it" do
            expect(declared.returns("School::Record", "save")).to eq ["bool"]
            expect(declared.returns("School::Lesson", "each_part")).to eq ["School::Lesson"]
          end

          it "finds the class a sig names from where it is written" do
            expect(declared.returns("School::Lesson", "prerequisites")).to eq [["Array", ["School::Lesson"]]]
            expect(declared.returns("School::Lesson", "by_tag"))
              .to eq [["Hash", ["Symbol"], ["School::Lesson", "NilClass"]]]
          end

          it "follows the superclass and the modules a class names" do
            expect(declared.returns("School::Lesson", "save")).to eq ["bool"]
            expect(declared.returns("School::Lesson", "title")).to eq ["String"]
          end

          it "reads a class method written with self or inside class << self" do
            expect(declared.class_returns("School::Lesson", "find", arguments: 1)).to eq ["School::Lesson", "NilClass"]
            expect(declared.class_returns("School::Lesson", "count")).to eq ["Integer"]
          end

          it "reads a class that is itself the value" do
            expect(declared.class_returns("School::Lesson", "kind_of", arguments: 1)).to eq [["Class", ["School::Record"]]]
            expect(declared.parameters("School::Lesson", "kind_of", class_method: true))
              .to eq("positional" => [[["Class", ["School::Lesson"]]]], "keywords" => {})
          end

          it "says nothing of a method with no sig, a void one, or an untyped result" do
            expect(declared.returns("School::Lesson", "unsigned")).to be_nil
            expect(declared.returns("School::Lesson", "initialize")).to be_nil
            expect(declared.returns("School::Lesson", "compare")).to be_nil
          end

          it "reads what each parameter takes, by position and by name" do
            expect(declared.parameters("School::Lesson", "initialize"))
              .to eq("positional" => [["String"], ["Integer"]], "keywords" => { "tags" => [["Array", ["String"]]] })
            expect(declared.parameters("School::Lesson", "compare"))
              .to eq("positional" => [["School::Lesson", "String"]], "keywords" => { "strict" => ["bool"] })
            expect(declared.parameters("School::Record", "find", class_method: true))
              .to eq("positional" => [["Integer"]], "keywords" => {})
          end

          it "reads the fields of a T::Struct" do
            expect(declared.returns("School::Enrolment", "lesson")).to eq ["School::Lesson"]
            expect(declared.returns("School::Enrolment", "grade")).to eq %w[Integer NilClass]
          end

          it "reads an RBI file, which is the same sigs over empty methods" do
            rbi = signatures(<<~RUBY)
              class ActiveRecord::Base
                sig { params(args: T.untyped).returns(T::Boolean) }
                def update(*args); end
              end

              class Lesson < ::ActiveRecord::Base
                include Lesson::GeneratedAttributeMethods

                module GeneratedAttributeMethods
                  sig { returns(::String) }
                  def title; end
                end
              end
            RUBY

            expect(rbi.returns("Lesson", "title")).to eq ["String"]
            expect(rbi.returns("Lesson", "update", arguments: 2)).to eq ["bool"]
          end

          it "reads a tuple as an Array, a shape as a Hash and a proc type as a Proc" do
            literal = signatures(<<~RUBY)
              class Lesson
                sig { returns([String, Integer]) }
                def pair; end

                sig { returns({ title: String }) }
                def shape; end

                sig { returns(T.proc.params(lesson: Lesson).returns(String)) }
                def callback; end
              end
            RUBY

            expect(literal.returns("Lesson", "pair")).to eq ["Array"]
            expect(literal.returns("Lesson", "shape")).to eq ["Hash"]
            expect(literal.returns("Lesson", "callback")).to eq ["Proc"]
          end

          it "reads a generic class of the project's own as the class alone, and a class of no one class as a Class" do
            generic = signatures(<<~RUBY)
              class Box; end

              class Lesson
                sig { returns(Box[String]) }
                def box; end

                sig { returns(T.class_of(T.untyped)) }
                def kind; end
              end
            RUBY

            expect(generic.returns("Lesson", "box")).to eq ["Box"]
            expect(generic.returns("Lesson", "kind")).to eq ["Class"]
          end

          it "says nothing of a result no class name can stand for" do
            unnamed = signatures(<<~RUBY)
              class Lesson
                sig { returns(T.nilable(T.untyped)) }
                def maybe; end

                sig { returns(T.any(String, T.untyped)) }
                def either; end

                sig { returns(Lesson.type) }
                def called; end

                sig { returns(kind::Inner) }
                def worked_out; end
              end
            RUBY

            expect(%w[maybe either called worked_out].map { |name| unnamed.returns("Lesson", name) }).to all(be_nil)
          end

          it "reads a sig that is still being written" do
            unfinished = signatures(<<~RUBY)
              class Lesson
                sig {}
                def title; end

                sig { returns(T.nilable) }
                def teacher; end

                sig { returns(T.class_of) }
                def kind; end

                sig { returns(T::Array[]) }
                def tags; end
              end
            RUBY

            expect(unfinished.returns("Lesson", "title")).to be_nil
            expect(unfinished.returns("Lesson", "teacher")).to be_nil
            expect(unfinished.returns("Lesson", "kind")).to eq ["Class"]
            expect(unfinished.returns("Lesson", "tags")).to eq [["Array"]]
          end

          it "leaves a parameter the method takes apart without a type" do
            taken_apart = signatures(<<~RUBY)
              class Lesson
                sig { params(pair: [String, Integer], teacher: Lesson).returns(String) }
                def assign((title, minutes), teacher); end
              end
            RUBY

            expect(taken_apart.parameters("Lesson", "assign"))
              .to eq("positional" => [nil, ["Lesson"]], "keywords" => {})
          end

          it "reads the sigs of a class whose superclass is not a constant" do
            built = signatures("class Lesson < Struct.new(:title)\n  sig { returns(String) }\n  def name; end\nend\n")

            expect(built.returns("Lesson", "name")).to eq ["String"]
          end

          it "gives a class none of the methods written where they belong to something else" do
            elsewhere = signatures(<<~RUBY)
              class Lesson
                class kind::Inner
                  sig { returns(String) }
                  def title; end
                end

                class << other
                  sig { returns(Integer) }
                  def count; end
                end

                sig { returns(String) }
                def name; end
              end
            RUBY

            expect(elsewhere.returns("Lesson", "title")).to be_nil
            expect(elsewhere.class_returns("Lesson", "count")).to be_nil
            expect(elsewhere.returns("Lesson", "name")).to eq ["String"]
          end

          it "follows only the modules the class itself names as constants" do
            mixed = signatures(<<~RUBY)
              module Titled
                sig { returns(String) }
                def title; end
              end

              module Graded
                sig { returns(Integer) }
                def grade; end
              end

              class Lesson
                Other.include Titled
                include Module.new
                include
                include(*EXTRAS)
                include Graded
              end
            RUBY

            expect(mixed.returns("Lesson", "title")).to be_nil
            expect(mixed.returns("Lesson", "grade")).to eq ["Integer"]
          end

          it "finds a module included inside class << self among the class's own methods" do
            extended = signatures(<<~RUBY)
              module Finders
                sig { returns(Integer) }
                def count; end
              end

              class Lesson
                class << self
                  include Finders
                end
              end
            RUBY

            expect(extended.class_returns("Lesson", "count")).to eq ["Integer"]
            expect(extended.returns("Lesson", "count")).to be_nil
          end

          it "reads only the fields of a T::Struct that are written with a name and a type" do
            fields = signatures(<<~RUBY)
              class Enrolment < T::Struct
                prop :grade
                const "lesson", String
                prop
                const :teacher, String
              end
            RUBY

            expect(fields.returns("Enrolment", "grade")).to be_nil
            expect(fields.returns("Enrolment", "lesson")).to be_nil
            expect(fields.returns("Enrolment", "teacher")).to eq ["String"]
          end

          it "makes the table Signatures takes, each name kept with where it was written" do
            read = described_class.read("class Lesson < Record\n  sig { returns(String) }\n  def title; end\nend\n")

            expect(read)
              .to eq("Lesson" => { "superclass" => "Record", "methods" => { "title" => reader(["Lesson|String"]) } })
          end

          it "counts the arguments a method takes, and names its first argument's class when it is only one" do
            counted = table(<<~RUBY)
              class Lesson
                sig { params(title: String, minutes: Integer, last: Symbol).returns(String) }
                def between(title, minutes = 30, last); end

                sig { params(title: String).returns(String) }
                def any_number(title, *rest); end

                sig { params(title: T.any(String, Symbol)).returns(String) }
                def either(title); end

                sig { params(kind: T.class_of(Lesson)).returns(String) }
                def of_kind(kind); end

                sig { returns(String) }
                def unsaid(title); end

                sig { params(minutes: Integer).returns(String) }
                def optional(minutes = 30); end

                sig { returns(String) }
                def none; end
              end
            RUBY

            expect(counted.dig("Lesson", "methods")).to eq(
              "between" => [[0, 2, 3, "String", ["String"]]], "any_number" => [[0, 1, -1, "String", ["String"]]],
              "either" => [[0, 1, 1, nil, ["String"]]], "of_kind" => [[0, 1, 1, nil, ["String"]]],
              "unsaid" => [[0, 1, 1, nil, ["String"]]], "optional" => [[0, 0, 1, nil, ["String"]]],
              "none" => reader(["String"])
            )
          end

          it "says what a method's parameters take only when its sig gives one of them a type" do
            taken = table(<<~RUBY)
              class Lesson
                sig { params(strict: T::Boolean).returns(String) }
                def keyed(strict:, loud: false); end

                sig { params(title: String).void }
                def positional(title); end

                sig { returns(String) }
                def unsaid(title, strict:); end

                sig { returns(String) }
                def none; end
              end
            RUBY

            expect(taken.dig("Lesson", "params")).to eq(
              "keyed" => { "positional" => [], "keywords" => { "strict" => ["bool"] } },
              "positional" => { "positional" => [["String"]], "keywords" => {} }
            )
          end

          it "takes each parameter's type from the name params gives it" do
            named = table(<<~RUBY)
              class Lesson
                sig { params(**shared, title: String, "minutes" => Integer).returns(String) }
                def assign(title, minutes); end

                sig { params(String).returns(String) }
                def unnamed(title); end

                sig { returns(String).checked(title: Symbol) }
                def checked(title); end
              end
            RUBY

            expect(named.dig("Lesson", "params"))
              .to eq("assign" => { "positional" => [["String"], nil], "keywords" => {} })
          end

          it "reads nothing from what only looks like a sig" do
            lookalikes = table(<<~RUBY)
              class Lesson
                sig
                def bare; end

                sig(&shared)
                def passed; end

                other { returns(Integer) }
                def another; end

                sig do
                  returns(Integer)
                rescue StandardError
                  nil
                end
                def rescued; end

                sig { returns(String) }
                def title; end
              end
            RUBY

            expect(lookalikes).to eq("Lesson" => { "methods" => { "title" => reader(["String"]) } })
          end

          it "reads a sig marked final as it reads any other" do
            final = table("class Lesson\n  sig(:final) { returns(String) }\n  def title; end\nend\n")

            expect(final).to eq("Lesson" => { "methods" => { "title" => reader(["String"]) } })
          end

          it "gives the class around it nothing from a sig over a method written on another object" do
            elsewhere = table(<<~RUBY)
              class Lesson
                sig { returns(String) }
                def other.title; end

                def title; end

                sig { returns(Integer) }
                def self.count; end
              end
            RUBY

            expect(elsewhere).to eq("Lesson" => { "class_methods" => { "count" => reader(["Integer"]) } })
          end

          it "gives a class above a sig none of what the sig says" do
            expect(table("sig { returns(String) }\nclass Lesson\n  def title; end\nend\n")).to eq("Lesson" => {})
          end

          it "reads a type written from the top" do
            rooted = table(<<~RUBY)
              class Lesson
                sig { returns(::T::Boolean) }
                def saved; end

                sig { returns(::T::Array[::String]) }
                def tags; end

                sig { returns(::T.nilable(::String)) }
                def title; end
              end
            RUBY

            expect(rooted.dig("Lesson", "methods")).to eq(
              "saved" => reader(["bool"]), "tags" => reader([["Array", ["String"]]]), "title" => reader(%w[String nil])
            )
          end

          it "reads one of several types as each of them once, whatever each holds" do
            several = table(<<~RUBY)
              class Lesson
                sig { returns(T.any(T.nilable(String), T.nilable(Integer))) }
                def grade; end

                sig { returns(T.any(T::Array[String], Integer)) }
                def tags; end

                sig { returns(T.proc.params(lesson: Lesson).void) }
                def callback; end
              end
            RUBY

            expect(several.dig("Lesson", "methods")).to eq(
              "grade" => reader(%w[String nil Integer]), "tags" => reader([["Array", ["String"]], "Integer"]),
              "callback" => reader(["Proc"])
            )
          end

          it "says nothing of a result that is worked out as the code runs" do
            worked_out = table(<<~RUBY)
              class Lesson
                sig { returns(lookup(String)) }
                def looked_up; end

                sig { returns(kind.inner) }
                def sent; end

                sig { returns(T.type_alias.freeze) }
                def on_t; end

                sig { returns(kinds[0]) }
                def indexed; end

                sig { returns(kind::Inner[String]) }
                def held; end
              end
            RUBY

            expect(worked_out).to eq("Lesson" => {})
          end

          it "takes no superclass from one that is not a class's name" do
            expect(table("class Tags < T::Set[String]\nend\n\nclass Plain\nend\n")).to eq("Tags" => {}, "Plain" => {})
          end

          it "names a class written from the top without the classes around it" do
            rooted = table(<<~RUBY)
              module School
                class ::Lesson
                  sig { returns(String) }
                  def title; end
                end
              end

              class ::Teacher
              end
            RUBY

            expect(rooted).to eq("School" => {}, "Lesson" => { "methods" => { "title" => reader(["String"]) } },
                                 "Teacher" => {})
          end

          it "looks first in the module named last, and in each module once" do
            mixed = table(<<~RUBY)
              class Lesson
                include Titled
                include Graded, Titled, Module.new
                prepend Audited
                extend Finders
              end
            RUBY

            expect(mixed).to eq("Lesson" => { "ancestors" => %w[Audited Graded Titled], "extends" => ["Finders"] })
          end

          it "reads a sig over attr_reader for each name written as a symbol" do
            readers = table(<<~RUBY)
              sig { returns(String) }
              attr_reader :name

              class Lesson
                attr_reader :unsigned

                sig { returns(String) }
                attr_reader

                sig { returns(String) }
                attr_reader :title, *OTHERS

                sig { void }
                attr_reader :nothing

                class << self
                  sig { returns(Integer) }
                  attr_reader :count
                end
              end
            RUBY

            expect(readers).to eq(
              "Object" => { "methods" => { "name" => reader(["String"]) } },
              "Lesson" => { "methods" => { "title" => reader(["String"]) },
                            "class_methods" => { "count" => reader(["Integer"]) } }
            )
          end

          it "reads nothing from a file that does not parse into classes" do
            expect(described_class.read("sig { returns(")).to eq({})
          end
        end
      end
    end
  end
end
