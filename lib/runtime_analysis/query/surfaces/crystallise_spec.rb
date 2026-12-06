# frozen_string_literal: true

require "stringio"
require "tmpdir"
require "fileutils"
require "runtime_analysis/query"
require "runtime_analysis/query/surfaces/cli"
require "runtime_analysis/query/surfaces/crystallise"

module RuntimeAnalysis
  module Query
    module Surfaces
      RSpec.describe Crystallise do
        around do |example|
          Dir.mktmpdir("ra-crystallise") do |dir|
            FileUtils.cp_r(File.join(RecordedValues.root, "."), dir)
            @root = File.realpath(dir)
            example.run
          end
        end

        let(:project) { Project.new(@root) }
        let(:graph) { Index.load(File.join(@root, "recording")) }
        let(:out) { StringIO.new }
        let(:source) { File.join(@root, "app/vx.rb") }

        subject(:crystallise) { described_class.new(graph, project, out: out) }

        def read_back(...)
          crystallise.call(["app/vx.rb"], notation: :rbs, write: true)
          declarations = nil
          expect { declarations = Index.declared(@root).declarations }.not_to output.to_stderr
          declarations.returns(...)
        end

        def doubled_for_announce
          doubled = Index.shape(classes: { "RSpec::Mocks::Double" => 1, "String" => 3 }, messages: {},
                                senders: {}, spec_calls: 4, run_calls: 0)
          allow(Index).to receive(:shapes).and_wrap_original do |shapes, *graph, **options|
            shapes.call(*graph, **options).tap do |made|
              allow(made).to receive(:argument_shape).and_call_original
              allow(made).to receive(:argument_shape).with("Vx::Planner#announce", 0).and_return(doubled)
            end
          end
        end

        let(:rbs) do
          <<~RBS
            # Written by `ra crystallise` from recorded runs.
            module Vx
              class Lesson
                def title: () -> String
                def minutes: () -> Integer
                def initialize: (String title, Integer minutes) -> void
                def summary: () -> String
              end

              class Catalog
                def initialize: (Array[untyped] lessons) -> void
                def find: (String title) -> Lesson?
                def all: () -> Array[Lesson]
              end

              class Planner
                def initialize: (Catalog catalog) -> void
                def plan: (String title) -> String?
                def announce: (String text, Lesson lesson) -> String
                def total_minutes: () -> Integer
                def minutes_of: (Lesson lesson) -> Integer
                def titles: () -> Array[String]
                def shouted: () -> Array[Array[untyped]]
              end

              class Event
                def initialize: (Hash[untyped, untyped] payload) -> void
                def method_missing: (Symbol name, *untyped) -> String
              end

              class Badge
                def initialize: (String name) -> void
              end

              class Registry
                def self.default: () -> Registry
                def award: (singleton(Badge) kind, String name) -> Badge
                def kinds: () -> Array[singleton(Badge)]
              end

              class Listener
                def created: (Event event) -> Array[String | Integer | bool]
              end
            end
          RBS
        end

        context "as RBS" do
          it "prints a file's classes as the source nests them, with each method a run called" do
            expect(crystallise.call(["app/vx.rb"], notation: :rbs)).to eq 0
            expect(out.string).to eq rbs
          end

          it "names the real class for a parameter a spec also passed a double for, since RBS runs nothing" do
            doubled_for_announce
            crystallise.call(["app/vx.rb"], notation: :rbs)

            expect(out.string).to include("def announce: (String text, Lesson lesson) -> String")
          end

          it "writes RBS that parses" do
            expect(read_back("Vx::Catalog", "find")).to eq ["Vx::Lesson", "NilClass"]
          end

          it "writes the file under sig when asked to, and says so" do
            crystallise.call(["app/vx.rb"], notation: :rbs, write: true)

            expect(File.read(File.join(@root, "sig/app/vx.rbs"))).to eq rbs
            expect(out.string).to eq "ra: wrote 21 methods to sig/app/vx.rbs\n"
          end

          it "counts one method as one" do
            File.write(source, "class Vx::Planner\n  def announce(text, lesson) = text\nend\n")
            crystallise.call(["app/vx.rb"], notation: :rbs, write: true)

            expect(out.string).to eq "ra: wrote 1 method to sig/app/vx.rbs\n"
          end

          it "writes RBS the editor reads back as the classes the run saw" do
            crystallise.call(["app/vx.rb"], notation: :rbs, write: true)
            declarations = Index.declared(@root).declarations

            expect(declarations.returns("Vx::Catalog", "find")).to eq ["Vx::Lesson", "NilClass"]
            expect(declarations.parameters("Vx::Planner", "announce"))
              .to eq("positional" => [["String"], ["Vx::Lesson"]], "keywords" => {})
          end

          it "writes over a file it wrote before, and leaves one it did not write" do
            crystallise.call(["app/vx.rb"], notation: :rbs, write: true)
            expect(crystallise.call(["app/vx.rb"], notation: :rbs, write: true)).to eq 0

            File.write(File.join(@root, "sig/app/vx.rbs"), "class Mine\nend\n")
            expect(crystallise.call(["app/vx.rb"], notation: :rbs, write: true)).to eq 1
            expect(File.read(File.join(@root, "sig/app/vx.rbs"))).to eq "class Mine\nend\n"
            expect(out.string)
              .to end_with("ra: sig/app/vx.rbs was not written by ra crystallise and is left as it is\n")
          end

          it "keeps a superclass, a class method and a private method as the source has them" do
            File.write(source, <<~RUBY)
              module Vx
                class Planner < Base
                  class << self
                    def titles = []
                  end

                  def self.plan(title) = nil

                  private

                  def announce(text, lesson) = text
                end
              end
            RUBY

            crystallise.call(["app/vx.rb"], notation: :rbs)

            expect(out.string).to include("  class Planner < Base\n")
            expect(out.string).to include("    private def announce: (String text, Lesson lesson) -> String\n")
            expect(out.string).not_to include("def self.plan")
          end

          it "writes a class built with a block as a class, beside any class its block declares" do
            File.write(source, <<~RUBY)
              module Vx
                Lesson = Struct.new(:title, :minutes) do
                  def summary = title

                  class Catalog
                    def find(title) = nil
                  end
                end
              end
            RUBY
            crystallise.call(["app/vx.rb"], notation: :rbs)

            expect(out.string).to eq <<~RBS
              # Written by `ra crystallise` from recorded runs.
              module Vx
                class Lesson
                  def summary: () -> String
                end

                class Catalog
                  def find: (String title) -> Lesson?
                end
              end
            RBS
          end

          it "leaves out a class no run called a method of, and a method written for one object alone" do
            File.write(source, <<~RUBY)
              module Vx
                class Draft
                  def publish = nil
                end

                class Planner
                  LIMIT = 3
                  DEFAULT = new(nil)

                  class << DEFAULT
                    def announce(text, lesson) = text
                  end

                  def plan(title) = nil
                end
              end
            RUBY
            crystallise.call(["app/vx.rb"], notation: :rbs)

            expect(out.string).to eq <<~RBS
              # Written by `ra crystallise` from recorded runs.
              module Vx
                class Planner
                  def plan: (String title) -> String?
                end
              end
            RBS
          end

          it "names classes from a module opened by its name from the top, whatever is written around it" do
            File.write(source, "module Other\n  module ::Vx\n    class Catalog\n      def find(title) = nil\n" \
                               "    end\n  end\nend\n")
            crystallise.call(["app/vx.rb"], notation: :rbs)

            expect(out.string)
              .to include("  module ::Vx\n    class Catalog\n      def find: (String title) -> Lesson?\n")
            expect(read_back("Vx::Catalog", "find")).to include("NilClass")
          end

          it "names a class inside the namespace nearest to it, when several are open around it" do
            expect(rbs_of("module Outer\n  module ::Vx\n    class Planner\n      class Lesson\n      end\n\n" \
                          "      def announce(text, lesson) = text\n    end\n  end\nend\n"))
              .to include("      def announce: (String text, ::Vx::Lesson lesson) -> String\n")
          end

          it "keeps a class's whole name in a file that does not open its namespace" do
            File.write(source, "class Vx::Planner\n  def announce(text, lesson) = text\nend\n")
            crystallise.call(["app/vx.rb"], notation: :rbs)

            expect(out.string).to include("  def announce: (String text, Vx::Lesson lesson) -> String\n")
          end
          it "writes a method from a block inside another block as the class's too" do
            File.write(source, <<~RUBY)
              module Vx
                class Registry
                  concerning :Kinds do
                    included do
                      def kinds = []
                    end
                  end
                end
              end
            RUBY
            crystallise.call(["app/vx.rb"], notation: :rbs)

            expect(out.string).to include("  class Registry\n    def kinds: () -> Array[singleton(Badge)]\n")
          end

          def rbs_of(text)
            File.write(source, text)
            crystallise.call(["app/vx.rb"], notation: :rbs)
            out.string.delete_prefix("# Written by `ra crystallise` from recorded runs.\n")
          end

          context "with a method written in class << self" do
            let(:opened) { "class << self\n      def default = new\n    end" }

            it "writes it as the class's own" do
              expect(rbs_of("module Vx\n  class Registry\n    #{opened}\n\n    def kinds = [Badge]\n  end\nend\n"))
                .to eq "module Vx\n  class Registry\n    def kinds: () -> Array[singleton(Badge)]\n" \
                       "    def self.default: () -> Registry\n  end\nend\n"
            end

            it "writes it as the class's own inside a class built with a block" do
              expect(rbs_of("module Vx\n  Registry = Struct.new(:name) do\n    #{opened}\n  end\nend\n"))
                .to eq "module Vx\n  class Registry\n    def self.default: () -> Registry\n  end\nend\n"
            end
          end

          it "leaves out a method written in the singleton class of anything but self" do
            expect(rbs_of("module Vx\n  class Registry\n    def kinds = [Badge]\n  end\n\n" \
                          "  class << Registry\n    def default = new\n  end\nend\n"))
              .to eq "module Vx\n  class Registry\n    def kinds: () -> Array[singleton(Badge)]\n  end\nend\n"
          end

          it "writes a class declared inside a block in the module around it" do
            expect(rbs_of("module Vx\n  concerning :Finding do\n    class Catalog\n      def find(title) = nil\n" \
                          "    end\n  end\nend\n"))
              .to eq "module Vx\n  class Catalog\n    def find: (String title) -> Lesson?\n  end\nend\n"
          end

          it "writes a method from a block a constant is given as the class's" do
            expect(rbs_of("module Vx\n  class Catalog\n    FINDERS = register do\n      def find(title) = nil\n" \
                          "    end\n  end\nend\n"))
              .to eq "module Vx\n  class Catalog\n    def find: (String title) -> Lesson?\n  end\nend\n"
          end

          it "names a class from the top where a nearer class of the same name would be found first" do
            File.write(source, <<~RUBY)
              module Vx
                class Planner
                  class Lesson
                  end

                  def announce(text, lesson) = text
                end
              end
            RUBY
            crystallise.call(["app/vx.rb"], notation: :rbs)

            expect(out.string).to include("    def announce: (String text, ::Vx::Lesson lesson) -> String\n")
          end
        end

        context "as Sorbet sigs" do
          it "prints each sig with the method it goes above" do
            expect(crystallise.call(["app/vx.rb"], notation: :sorbet)).to eq 0

            expect(out.string).to include(
              "app/vx.rb:5\n  sig { params(title: String, minutes: Integer).void }\n  def initialize(title, minutes)\n"
            )
            expect(File.read(source)).to eq RecordedValues.source
          end

          it "writes each sig above its method, and extends T::Sig in each class that gains one" do
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)
            text = File.read(source)

            expect(text).to include(<<-RUBY)
  class Lesson
    extend T::Sig

    attr_reader :title, :minutes

    sig { params(title: String, minutes: Integer).void }
    def initialize(title, minutes)
            RUBY
            expect(text)
              .to include("    sig { params(title: String).returns(T.nilable(Lesson)) }\n    def find(title)")
            expect(text.scan("extend T::Sig").size).to eq 7
            expect(out.string).to eq "ra: wrote 18 sigs to app/vx.rb\n"
          end

          it "leaves the blank line a class opens with as the one after extend T::Sig" do
            File.write(source, "module Vx\n  class Planner\n\n    def announce(text, lesson) = text\n  end\nend\n")
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)

            expect(File.read(source)).to eq <<~RUBY
              module Vx
                class Planner
                  extend T::Sig

                  sig { params(text: String, lesson: Lesson).returns(String) }
                  def announce(text, lesson) = text
                end
              end
            RUBY
          end

          it "puts extend T::Sig and a blank line above the sig of a method the class opens with" do
            File.write(source, "module Vx\n  class Planner\n    def announce(text, lesson) = text\n  end\nend\n")
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)

            expect(File.read(source)).to eq <<~RUBY
              module Vx
                class Planner
                  extend T::Sig

                  sig { params(text: String, lesson: Lesson).returns(String) }
                  def announce(text, lesson) = text
                end
              end
            RUBY
          end

          it "prints a sig as it would stand above its method, and nothing else" do
            File.write(source, "module Vx\n  class Planner\n    def announce(text, lesson) = text\n  end\nend\n")
            crystallise.call(["app/vx.rb"], notation: :sorbet)

            expect(out.string).to eq "app/vx.rb:3\n  sig { params(text: String, lesson: Lesson).returns(String) }\n" \
                                     "  def announce(text, lesson) = text\n"
          end

          it "extends T::Sig once in a class that already does, and still writes its sigs" do
            File.write(source, "module Vx\n  class Planner\n    extend T::Sig\n\n" \
                               "    def announce(text, lesson) = text\n  end\nend\n")
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)

            expect(File.read(source).scan("extend T::Sig").size).to eq 1
            expect(File.read(source)).to include("    sig { params(text: String, lesson: Lesson).returns(String) }\n")
          end

          it "leaves a method written on the line its class opens on, which has no line above it" do
            File.write(source, "module Vx\n  class Planner; def announce(text, lesson) = text; end\nend\n")

            expect(crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)).to eq 1
            expect(out.string).to eq "ra: no sig to add to app/vx.rb\n"
          end

          it "breaks a sig that would run past a hundred columns where it is indented" do
            deep = " " * 44
            File.write(source, "module Vx\n  class Planner\n#{deep}def announce(text, lesson) = text\n  end\nend\n")
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)

            expect(File.read(source)).to include("#{deep}sig do\n#{deep}  params(\n#{deep}    text: String,\n")
          end

          def sorbet_of(text)
            File.write(source, text)
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)
            File.read(source)
          end

          it "extends T::Sig inside class << self as well as in the class, since each takes its own sigs" do
            expect(sorbet_of("module Vx\n  class Registry\n    class << self\n      def default = new\n    end\n\n" \
                             "    def kinds = [Badge]\n  end\nend\n")).to eq <<~RUBY
                               module Vx
                                 class Registry
                                   extend T::Sig

                                   class << self
                                     extend T::Sig

                                     sig { returns(Registry) }
                                     def default = new
                                   end

                                   sig { returns(T::Array[T.class_of(Badge)]) }
                                   def kinds = [Badge]
                                 end
                               end
                             RUBY
          end

          it "leaves a method outside any class as it is" do
            written = sorbet_of("def helper = 1\n\nmodule Vx\n  class Catalog\n    def find(title) = nil\n  end\nend\n")

            expect(written).to start_with("def helper = 1\n\nmodule Vx\n  class Catalog\n    extend T::Sig\n")
          end

          it "does not take another object's extend, or an include, for the class extending T::Sig" do
            written = sorbet_of("module Vx\n  class Catalog\n    Other.extend T::Sig\n    include T::Sig\n\n" \
                                "    def find(title) = nil\n  end\nend\n")

            expect(written).to start_with("module Vx\n  class Catalog\n    extend T::Sig\n\n    Other.extend T::Sig\n")
          end

          it "extends T::Sig in a class that extends something else, or has extend written with nothing after it" do
            File.write(source, "module Vx\n  class Catalog\n    extend\n    extend Enumerable\n" \
                               "    def find(title) = nil\n  end\nend\n")
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)

            expect(File.read(source)).to start_with("module Vx\n  class Catalog\n    extend T::Sig\n\n    extend\n")
          end

          it "writes a parameter that takes a class as the class, and not an instance of it" do
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)

            expect(File.read(source)).to include(
              "    sig { params(kind: T.class_of(Badge), name: String).returns(Badge) }\n    def award(kind, name)"
            )
          end

          context "with methods written inside blocks" do
            before do
              File.write(source, <<~RUBY)
                module Vx
                  module Registry
                    extend ActiveSupport::Concern

                    class_methods do
                      def default = nil
                    end

                    included do
                      def kinds = []
                    end
                  end
                end
              RUBY
            end

            it "extends T::Sig inside a class_methods block, which is a module of its own" do
              crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)

              expect(File.read(source)).to eq <<~RUBY
                module Vx
                  module Registry
                    extend ActiveSupport::Concern

                    class_methods do
                      extend T::Sig

                      sig { returns(Registry) }
                      def default = nil
                    end

                    included do
                      def kinds = []
                    end
                  end
                end
              RUBY
            end

            it "gives no sig to a method in any other block, where nothing says what would run it" do
              crystallise.call(["app/vx.rb"], notation: :sorbet)

              expect(out.string).not_to include("def kinds")
            end

            it "still writes both in RBS, as methods of the module" do
              crystallise.call(["app/vx.rb"], notation: :rbs)

              expect(out.string)
                .to include("    def self.default: () -> Registry\n    def kinds: () -> Array[singleton(Badge)]\n")
            end
          end

          it "leaves untyped a parameter a spec passed a double for, since Sorbet checks each call" do
            doubled_for_announce
            crystallise.call(["app/vx.rb"], notation: :sorbet)

            expect(out.string).to include("sig { params(text: T.untyped, lesson: Lesson).returns(String) }")
          end

          it "leaves the file running as it did" do
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)

            expect(RubyParsing.errors_in(File.read(source))).to eq []
            expect(File.read(source).lines - RecordedValues.source.lines)
              .to all(match(/\A\s*(sig \{.*\}|extend T::Sig)?\n\z/))
          end

          it "extends T::Sig inside the block of a class built with one" do
            File.write(source, "module Vx\n  Lesson = Struct.new(:title) do\n    def summary = title\n  end\nend\n")
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)

            expect(File.read(source)).to eq <<~RUBY
              module Vx
                Lesson = Struct.new(:title) do
                  extend T::Sig

                  sig { returns(String) }
                  def summary = title
                end
              end
            RUBY
          end

          it "leaves out a method with a parameter that has no name, which a sig cannot say" do
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)

            expect(File.read(source)).to include("      @payload = payload\n    end\n\n    def method_missing(name, *)")
          end

          it "adds nothing the second time" do
            crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)
            once = File.read(source)
            out.truncate(0)
            out.rewind

            expect(crystallise.call(["app/vx.rb"], notation: :sorbet, write: true)).to eq 1
            expect(File.read(source)).to eq once
            expect(out.string).to eq "ra: no sig to add to app/vx.rb\n"
          end
        end

        it "says so when no run called a method of the file" do
          File.write(File.join(@root, "app/unrun.rb"), "class Unrun\n  def idle = 1\nend\n")

          expect(crystallise.call(["app/unrun.rb"], notation: :rbs)).to eq 1
          expect(out.string).to eq "ra: no run called a method of app/unrun.rb\n"
        end

        it "fails when any of several files had nothing to show, wherever it comes among them" do
          File.write(File.join(@root, "app/unrun.rb"), "class Unrun\n  def idle = 1\nend\n")

          expect(crystallise.call(["app/unrun.rb", "app/vx.rb"], notation: :rbs)).to eq 1
          expect(crystallise.call(["app/vx.rb", "app/unrun.rb"], notation: :rbs)).to eq 1
        end

        describe ".command" do
          let(:line) { Cli.command_line }
          let(:graphs) { Index }

          def run(*argv)
            where = ["--root", @root, "--recording", File.join(@root, "recording")]
            described_class.command(argv + where, line, graphs, out)
          end

          it "takes the notation and whether to write from the command line" do
            run("app/vx.rb", "--rbs", "--write")

            expect(File).to exist(File.join(@root, "sig/app/vx.rbs"))
          end

          it "writes for Sorbet in a project with a sorbet directory, and RBS in one with sig" do
            FileUtils.mkdir_p(File.join(@root, "sorbet"))
            run("app/vx.rb")
            expect(out.string).to include("sig { ")

            FileUtils.rm_rf(File.join(@root, "sorbet"))
            FileUtils.mkdir_p(File.join(@root, "sig"))
            out.truncate(0)
            run("app/vx.rb")
            expect(out.string).to include("def summary: () -> String")
          end

          it "asks which notation when the project shows neither, or both" do
            expect { run("app/vx.rb") }.to raise_error(ArgumentError, /--sorbet or --rbs/)

            FileUtils.mkdir_p([File.join(@root, "sorbet"), File.join(@root, "sig")])
            expect { run("app/vx.rb") }.to raise_error(ArgumentError, /--sorbet or --rbs/)
          end

          it "needs a file" do
            expect { run("--rbs") }.to raise_error(ArgumentError, /needs a file/)
          end
        end
      end

      class Crystallise
        RSpec.describe Crystallise, "naming what a writer adds" do
          let(:nothing_seen) { Subject.new("app/vx.rb", "", [nil, nil], nil) }

          it "calls what the RBS file gains a method, and what the Sorbet edit gains a sig" do
            expect(RbsFile.new(nothing_seen).noun).to eq "method"
            expect(SorbetEdit.new(nothing_seen).noun).to eq "sig"
          end
        end
      end
    end
  end
end
