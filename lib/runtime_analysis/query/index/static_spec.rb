# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"
require "tmpdir"
require "fileutils"
require "runtime_analysis/query/project"
require "runtime_analysis/query/index/static"

module RuntimeAnalysis
  module Query
    module Index
      class Static
        module StaticFixture
          CODE = <<~RUBY
            module Billing
              class Checkout
                attr_accessor :gateway
                attr_reader :notifier

                def self.build(order) = new
                def complete(order, retries = 1, *rest, notify:, memo: nil, **extra, &block) = order
                def helper = 1

                private

                def hidden = 2

                protected def guarded = 3

                class << self
                  def factory = new
                end

                class_methods do
                  def register(order) = order
                end
              end
            end

            class Curriculum
              def unlocked_for(student) = []
              def archived_books = []
              def unlocked? = true
              private :archived_books
            end

            class Book
              def unlocked? = true
            end
          RUBY

          SPEC = <<~RUBY
            RSpec.describe Enrollment do
              let(:curriculum) { instance_double(Curriculum) }
              let(:book) { instance_double(Book, unlocked?: true, id: 1) }
              let(:gateway) { double("gateway", charge: :ok) }

              describe "#unlock_next" do
                it "unlocks the next book" do
                  allow(curriculum).to receive(:unlocked_for).and_return([:geometry])
                  allow(Billing::Gateway).to receive(:charge) { Receipt.new(id: 1) }
                  expect(curriculum).to receive_messages(next_after: nil, weeks_for: 3)
                  allow_any_instance_of(Report).to receive(:summary_line).and_return("x")
                  stub = instance_double("Scheduler", advance: book)
                  allow(other).to receive(:thing).and_return(unknown_thing(1))
                end
              end
            end
          RUBY

          COLOCATED_SPEC = <<~RUBY
            module Billing
              RSpec.describe Checkout do
                let(:gateway) { instance_double(Billing::Gateway) }

                it "refunds" do
                  allow(gateway).to receive(:refund).and_return(:ok)
                end

                def helper_in_spec = 1
              end
            end
          RUBY

          def self.write(dir)
            FileUtils.mkdir_p(File.join(dir, "app", "billing"))
            FileUtils.mkdir_p(File.join(dir, "spec", "models"))
            File.write(File.join(dir, "app", "billing", "checkout.rb"), CODE)
            File.write(File.join(dir, "spec", "models", "enrollment_spec.rb"), SPEC)
            File.write(File.join(dir, "app", "billing", "checkout_spec.rb"), COLOCATED_SPEC)
          end

          def self.spec = SPEC
        end

        RSpec.describe Static do
          around do |example|
            Dir.mktmpdir do |dir|
              @dir = dir
              StaticFixture.write(dir)
              example.run
            end
          end

          subject(:static) { described_class.new(Project.new(@dir)) }

          describe "#methods" do
            it "resolves nested namespaces, class methods and attr expansions" do
              identities = static.methods.map(&:identity)
              expect(identities).to include("Billing::Checkout.build", "Billing::Checkout.factory",
                                            "Billing::Checkout#complete", "Billing::Checkout#gateway",
                                            "Billing::Checkout#gateway=", "Billing::Checkout#notifier",
                                            "Curriculum#unlocked_for", "Book#unlocked?")
              expect(identities).not_to include("Billing::Checkout#notifier=")
            end

            it "tells a class method from an instance method" do
              expect(static.method("Billing::Checkout.build").class_method).to be(true)
              expect(static.method("Billing::Checkout#helper").class_method).to be(false)
            end

            it "reads the block given to Struct.new and the like as the body of the class the constant names" do
              visitor = CodeVisitor.new("app/log.rb")
              RubyParsing.tree_of(<<~RUBY).accept(visitor)
                module Log
                  Event = Struct.new(:id) do
                    def to_h = {}
                    def self.build = new

                    class Payload
                      def keys = []
                    end
                  end

                  LIMITS = Limits.load do
                    def unrelated = 1
                  end

                  def self.helper = 1
                end
              RUBY

              expect(visitor.methods.map(&:identity))
                .to eq %w[Log::Event#to_h Log::Event.build Log::Payload#keys Log#unrelated Log.helper]
              expect(visitor.classes.map(&:to_a))
                .to eq [["Log", "app/log.rb", 1], ["Log::Event", "app/log.rb", 2], ["Log::Payload", "app/log.rb", 6]]
            end

            it "keeps going past a class whose name the parser could not read, as a generator template has" do
              visitor = CodeVisitor.new("lib/generators/templates/migration.rb")
              source = <<~RUBY
                class <%= migration_class_name %> < ActiveRecord::Migration
                  def change = 1
                end

                class Real
                  def ok = 2
                end
              RUBY

              expect { RubyParsing.tree_of(source).accept(visitor) }.not_to raise_error
              expect(visitor.methods.map(&:identity)).to include("Real#ok")
              expect(visitor.classes.map(&:name)).to eq %w[Real]
            end

            it "keeps going past a class whose name stops at its ::, as a file saved half typed has" do
              visitor = CodeVisitor.new("lib/school.rb")
              source = <<~RUBY
                class School::; def lost = 1; end

                class Real
                  def ok = 2
                end
              RUBY

              expect { RubyParsing.tree_of(source).accept(visitor) }.not_to raise_error
              expect(visitor.methods.map(&:identity)).to include("Real#ok")
              expect(visitor.classes.map(&:name)).to eq %w[Real]
            end

            it "leaves out what is written for another object's singleton class inside a class body" do
              visitor = CodeVisitor.new("app/registry.rb")
              RubyParsing.tree_of(<<~RUBY).accept(visitor)
                class Registry
                  class << DEFAULTS
                    def lookup = 1
                  end

                  class << self
                    def build = new
                  end

                  def find = 2
                end
              RUBY

              expect(visitor.methods.map(&:identity)).to eq %w[Registry.build Registry#find]
            end

            it "leaves out a method written on another object inside a class body" do
              visitor = CodeVisitor.new("app/registry.rb")
              RubyParsing.tree_of(<<~RUBY).accept(visitor)
                class Registry
                  def DEFAULTS.lookup = 1
                  def self.build = new
                  def find = 2
                end
              RUBY

              expect(visitor.methods.map(&:identity)).to eq %w[Registry.build Registry#find]
            end

            it "reads a class_methods block as class-method definitions" do
              expect(static.methods.map(&:identity)).to include("Billing::Checkout.register")
              expect(static.methods.map(&:identity)).not_to include("Billing::Checkout#register")
            end

            it "leaves a spec kept next to its code out of the method index" do
              expect(static.methods.map(&:identity)).not_to include("Billing#helper_in_spec")
            end

            it "honours private sections, inline modifiers and post-hoc private :name" do
              expect(static.method("Billing::Checkout#hidden").visibility).to eq :private
              expect(static.method("Billing::Checkout#guarded").visibility).to eq :protected
              expect(static.method("Billing::Checkout#helper").visibility).to eq :public
              expect(static.method("Billing::Checkout.factory").visibility).to eq :public
              expect(static.method("Curriculum#archived_books").visibility).to eq :private
              expect(static.method("Curriculum#unlocked?").visibility).to eq :public
            end

            def visited(source)
              CodeVisitor.new("app/lesson.rb").tap { |visitor| RubyParsing.tree_of(source).accept(visitor) }
            end

            def methods_in(source)
              visited(source).methods
            end

            def visibilities_in(source)
              methods_in(source).map { |method| [method.identity, method.visibility] }
            end

            it "follows a private section to the end of its class, at any depth" do
              visibilities = visibilities_in(<<~RUBY)
                module School
                  class Lesson
                    def title = 1
                    private
                    def notes = 2
                  end

                  def self.open = 3
                end

                class Roll
                  private
                  def names = 4
                end

                def loose = 5
              RUBY

              expect(visibilities).to eq [["School::Lesson#title", :public], ["School::Lesson#notes", :private],
                                          ["School.open", :public], ["Roll#names", :private]]
            end

            it "leaves the methods after an inline modifier as they were" do
              visibilities = visibilities_in("class Lesson\n  private def notes = 1\n  def title = 2\nend\n")

              expect(visibilities).to eq [["Lesson#notes", :private], ["Lesson#title", :public]]
            end

            it "makes a named method private in the class that says so, and in no other" do
              visibilities = visibilities_in(<<~RUBY)
                class Lesson
                  def notes = 1
                end

                class Roll
                  def notes = 2
                  private :notes
                end
              RUBY

              expect(visibilities).to eq [["Lesson#notes", :public], ["Roll#notes", :private]]
            end

            it "reads an attr written inside class << self as a class method, and gives an attr no parameters" do
              methods = methods_in(<<~RUBY)
                class Roll
                  class << self
                    attr_accessor :school
                  end

                  attr_reader :names
                end
              RUBY

              expect(methods.map { |method| [method.identity, method.class_method, method.params] })
                .to eq [["Roll.school", true, []], ["Roll.school=", true, []], ["Roll#names", false, []]]
            end

            it "leaves out an attr whose names are worked out as the program runs" do
              methods = methods_in("class Roll\n  attr_reader(*NAMES)\n  attr_reader :size\nend\n")

              expect(methods.map(&:identity)).to eq %w[Roll#size]
            end

            it "records a method defined inside another" do
              methods = methods_in("class Roll\n  def open\n    def close = 1\n  end\nend\n")

              expect(methods.map(&:identity)).to eq %w[Roll#open Roll#close]
            end

            it "names a class written from the top level without the namespace around it" do
              visitor = visited(<<~RUBY)
                module School
                  class ::Roll
                    def names = 1
                  end
                end

                class ::Term
                  def weeks = 2
                end
              RUBY

              expect(visitor.methods.map(&:identity)).to eq %w[Roll#names Term#weeks]
              expect(visitor.classes.map(&:name)).to eq %w[School Roll Term]
            end

            it "reads the classes written inside one whose name it cannot read" do
              methods = methods_in(<<~RUBY)
                class school::Roll
                  class ::Term
                    def weeks = 1
                  end
                end
              RUBY

              expect(methods.map(&:identity)).to eq %w[Term#weeks]
            end

            it "names a class built outside any namespace by its constant alone" do
              methods = methods_in("Event = Struct.new(:id) do\n  def to_h = {}\nend\n")

              expect(methods.map(&:identity)).to eq %w[Event#to_h]
            end

            it "names a class written inside class << self after the class around it" do
              methods = methods_in(<<~RUBY)
                class Roll
                  class << self
                    class Entry
                      def name = 1
                    end
                  end
                end
              RUBY

              expect(methods.map(&:identity)).to eq %w[Roll::Entry#name]
            end

            it "does not take a constant for a class unless it is built with a block" do
              visitor = visited(<<~RUBY)
                module School
                  LIMIT = 3
                  RATE = Rate.new(3)
                  Entry = Struct.new(:name, &fields)

                  def self.open = 1
                end
              RUBY

              expect(visitor.classes.map(&:name)).to eq %w[School]
              expect(visitor.methods.map(&:identity)).to eq %w[School.open]
            end

            it "does not take attr_reader sent to another object for an attr of this class" do
              methods = methods_in("class Roll\n  config.attr_reader :school\n  def names = 1\nend\n")

              expect(methods.map(&:identity)).to eq %w[Roll#names]
            end

            it "takes class_methods for the body of class methods only when it is given a block" do
              with_block, without = RubyParsing.tree_of("class_methods do\nend\nclass_methods\n").statements.body

              expect(Nodes.class_methods_block?(with_block)).to be(true)
              expect(Nodes.class_methods_block?(without)).to be(false)
            end

            it "leaves out the parameters a method takes without naming" do
              methods = methods_in("class Roll\n  def pass(*, **, &) = 1\n  def forward(...) = 2\nend\n")

              expect(methods.map(&:params)).to eq [[], []]
            end

            it "makes the methods named in an Array private" do
              methods = methods_in(<<~RUBY)
                class Lesson
                  def title = 1
                  def minutes = 2
                  def teacher = 3
                  private [:title, :minutes]
                end
              RUBY

              expect(methods.map(&:visibility)).to eq %i[private private public]
            end

            it "leaves methods as they were when the names are worked out as the program runs" do
              methods = methods_in("class Lesson\n  def title = 1\n  private(*HIDDEN)\nend\n")

              expect(methods.map { |method| [method.identity, method.visibility] }).to eq [["Lesson#title", :public]]
            end

            it "reads past private written outside any class" do
              methods = methods_in(<<~RUBY)
                private
                private def before = 1

                class Lesson
                  def title = 1
                end

                private def after = 2
              RUBY

              expect(methods.map { |method| [method.identity, method.visibility] }).to eq [["Lesson#title", :public]]
            end

            it "names a parameter the method takes apart as destructured" do
              assign = methods_in("class Lesson\n  def assign((title, minutes), teacher) = 1\nend\n").first

              expect(assign.params).to eq [%i[destructured req], %i[teacher req]]
            end

            it "records file, line span and parameters" do
              complete = static.method("Billing::Checkout#complete")
              expect(complete.file).to eq "app/billing/checkout.rb"
              expect(complete.line).to eq 7
              expect(complete.end_line).to eq 7
              expect(complete.params).to eq [%i[order req], %i[retries opt], %i[rest rest], %i[notify keyreq],
                                             %i[memo key], %i[extra keyrest], %i[block block]]
            end
          end

          it "lists a class's public methods, the classes seen and the implementers of a message" do
            expect(static.public_methods_of("Curriculum").map(&:name)).to eq %w[unlocked_for unlocked?]
            expect(static.classes.map(&:name)).to eq %w[Billing Billing::Checkout Curriculum Book]
            expect(static.implementers_of("#unlocked?")).to contain_exactly("Curriculum", "Book")
            expect(static.implementers_of("build")).to eq []
          end

          it "answers nil for a method the source does not define" do
            expect(static.method("Billing::Checkout#refund")).to be_nil
          end

          it "names an implementer once however many times it defines the message" do
            File.write(File.join(@dir, "app", "book.rb"), "class Book\n  def unlocked? = false\nend\n")

            expect(static.implementers_of("unlocked?")).to eq %w[Curriculum Book]
          end

          it "reads the files in path order, whatever order the directories are given in" do
            FileUtils.mkdir_p(File.join(@dir, "lib"))
            File.write(File.join(@dir, "lib", "roll.rb"), "class Roll\nend\n")
            static = described_class.new(Project.new(@dir), code_dirs: %w[lib app])

            expect(static.classes.map(&:name)).to eq %w[Billing Billing::Checkout Curriculum Book Roll]
          end

          describe "#stubs" do
            let(:stubs) { static.stubs }

            def stub(message)
              stubs.find { |s| s.message == message }
            end

            it "resolves a let-bound instance_double receiver and classifies a literal array return" do
              unlocked = stub("unlocked_for")
              expect(unlocked.kind).to eq :allow_receive
              expect(unlocked.klass).to eq "Curriculum"
              expect(unlocked.receiver).to eq "curriculum"
              expect(unlocked.returns.klass).to eq "Array"
              expect(unlocked.returns.elements).to eq ["Symbol"]
              expect(unlocked.example_location).to eq "spec/models/enrollment_spec.rb:7"
              expect(unlocked.description).to eq "Enrollment #unlock_next unlocks the next book"
              expect(unlocked.line).to eq 8
            end

            it "reads a spec kept next to its code" do
              refund = stub("refund")
              expect(refund.klass).to eq "Billing::Gateway"
              expect(refund.example_location).to eq "app/billing/checkout_spec.rb:5"
            end

            it "reads a constant receiver, a block return and a constructed value" do
              charge = stubs.find { |s| s.message == "charge" && s.kind == :allow_receive }
              expect(charge.klass).to eq "Billing::Gateway"
              expect(charge.returns.klass).to eq "Receipt"
            end

            it "expands receive_messages and any_instance_of" do
              expect(stub("next_after")).to have_attributes(kind: :expect_receive, klass: "Curriculum")
              expect(stub("next_after").returns.klass).to eq "NilClass"
              expect(stub("weeks_for").returns.klass).to eq "Integer"
              expect(stub("summary_line")).to have_attributes(kind: :allow_any_instance, klass: "Report",
                                                              returns: have_attributes(klass: "String"))
            end

            it "records instance_double and double message hashes, including string class names" do
              doubles = stubs.select { |s| s.kind == :instance_double }
              expect(doubles.map { |s| [s.klass, s.message] })
                .to include(%w[Book unlocked?], %w[Book id], %w[Scheduler advance])
              expect(stubs.find { |s| s.klass == "Scheduler" }.returns.klass).to eq "Book"
              expect(stubs.find { |s| s.kind == :double }).to have_attributes(klass: nil, message: "charge")
              expect(stubs.find { |s| s.kind == :double }.returns.klass).to eq "Symbol"
              expect(stubs.find { |s| s.klass == "Curriculum" && s.kind == :instance_double }.message).to be_nil
            end

            it "reads a spec once when one directory holds both the code and its specs" do
              static = described_class.new(Project.new(@dir), code_dirs: %w[app], spec_dirs: %w[app])

              expect(static.stubs.map(&:message)).to eq [nil, "refund"]
            end

            it "takes no stub from code that is not a spec" do
              File.write(File.join(@dir, "app", "sandbox.rb"), "allow(ledger).to receive(:post)\n")

              expect(stub("post")).to be_nil
            end

            context "with a spec written less plainly" do
              def stubs_in(source)
                File.write(File.join(@dir, "spec", "models", "lesson_spec.rb"), source)
                static.stubs.select { |stub| stub.file == "spec/models/lesson_spec.rb" }
              end

              it "records a stub that says nothing of what it returns" do
                stubs = stubs_in(<<~RUBY)
                  it "titles" do
                    allow(lesson).to receive(:title)
                    allow(lesson).to receive(:label) { }
                  end
                RUBY

                expect(stubs.map { |stub| [stub.message, stub.returns] }).to eq [["title", nil], ["label", nil]]
              end

              it "does not guess at a receiver or a return it cannot follow to a class" do
                graded = stubs_in(<<~RUBY).first
                  it "grades" do
                    allow(@lesson).to receive(:grade).and_return(factory.new)
                  end
                RUBY

                expect(graded).to have_attributes(klass: nil, receiver: "@lesson")
                expect(graded.returns).to have_attributes(klass: "unknown", source: "factory.new")
              end

              it "reads the messages receive_messages names outright, and no others" do
                stubs = stubs_in(<<~RUBY)
                  it "names" do
                    allow(lesson).to receive_messages(1 => 2, "name" => 3, **more)
                  end
                RUBY

                expect(stubs.map(&:message)).to eq ["name"]
              end

              it "reads the stubs of a group and an example with no description, past a let it cannot read" do
                untitled = stubs_in(<<~RUBY).first
                  describe do
                    let(:plain)
                    let(name) { 1 }

                    it do
                      allow(lesson).to receive(:untitled)
                    end
                  end
                RUBY

                expect(untitled).to have_attributes(message: "untitled", description: "",
                                                    example_location: "spec/models/lesson_spec.rb:5")
              end

              it "takes no stub from an expectation that is about something else" do
                stubs = stubs_in(<<~RUBY)
                  it "checks" do
                    expect(lesson).to eq(1)
                    expect(lesson).to have_attributes(title: "Sums")
                    expect(lesson).not_to receive(:grade)
                    is_expected.to receive(:title)
                    matcher = receive(:title)
                    allow(lesson).to matcher
                    allow(lesson).to receive_messages(defaults)
                  end
                RUBY

                expect(stubs).to eq []
              end

              it "follows a matcher through the calls chained on it" do
                stubs = stubs_in(<<~RUBY)
                  it "titles" do
                    allow(lesson).to receive(:title).with(1).once.and_return("Sums")
                    allow(lesson).to receive_messages(minutes: 40).once
                  end
                RUBY

                expect(stubs.map { |stub| [stub.message, stub.returns.klass] })
                  .to eq [%w[title String], %w[minutes Integer]]
              end

              it "does not guess what a block it cannot read to its end returns" do
                names = stubs_in(<<~RUBY).find { |stub| stub.message == "names" }
                  let(:roll) do
                    instance_double(Roll)
                  rescue StandardError
                    nil
                  end

                  it "calls" do
                    allow(roll).to receive(:names, &names)
                  end
                RUBY

                expect(names).to have_attributes(klass: nil, returns: nil)
              end

              it "resolves a let only where its bare name is written, and through a let that returns it" do
                stubs = stubs_in(<<~RUBY).select(&:message)
                  let(:lesson) { instance_double(Lesson) }
                  let(:current) { lesson }

                  it "teaches" do
                    allow(school.lesson).to receive(:a)
                    allow(lesson(1)).to receive(:b)
                    allow(lesson { 1 }).to receive(:c)
                    allow(lesson).to receive(:d)
                    allow(current).to receive(:e)
                  end
                RUBY

                expect(stubs.map { |stub| [stub.message, stub.klass] })
                  .to eq [["a", nil], ["b", nil], ["c", nil], %w[d Lesson], %w[e Lesson]]
              end

              it "reads a local that carries a let's name as the let" do
                title = stubs_in(<<~RUBY).find(&:message)
                  let(:lesson) { instance_double(Lesson) }

                  it "teaches" do
                    [lesson].each { |lesson| allow(lesson).to receive(:title) }
                  end
                RUBY

                expect(title.klass).to eq "Lesson"
              end

              it "does not take a stubbed message for a let" do
                title = stubs_in(<<~RUBY).last
                  it "teaches" do
                    allow(school).to receive(:lesson) { instance_double(Lesson) }
                    allow(lesson).to receive(:title)
                  end
                RUBY

                expect(title).to have_attributes(message: "title", klass: nil)
              end

              it "keeps the class it read for a let when a later let of that name cannot be read" do
                title = stubs_in(<<~RUBY).last
                  let(:lesson) { instance_double(Lesson) }

                  context "when built" do
                    let(:lesson) { build(:lesson) }

                    it "teaches" do
                      allow(lesson).to receive(:title)
                    end
                  end
                RUBY

                expect(title).to have_attributes(message: "title", klass: "Lesson")
              end

              it "reads every kind of double and of expectation" do
                stubs = stubs_in(<<~RUBY)
                  it "doubles" do
                    object_double(Lesson.new, title: 1)
                    class_double(Lesson, find: nil)
                    double("lesson", { minutes: 40 })
                    expect_any_instance_of(Lesson).to receive(:grade)
                    allow_any_instance_of(Lesson).to receive(:pages)
                    expect(Lesson).to receive(:count)
                    allow(Lesson).to receive(:first)
                  end
                RUBY

                expect(stubs.map { |stub| [stub.kind, stub.message] })
                  .to eq [[:instance_double, "title"], [:class_double, "find"], [:double, "minutes"],
                          [:expect_any_instance, "grade"], [:allow_any_instance, "pages"],
                          [:expect_receive, "count"], [:allow_receive, "first"]]
              end

              it "classifies what a stub returns only as far as the source says" do
                stubs = stubs_in(<<~RUBY).select(&:message)
                  let(:book) { instance_double(Book) }

                  it "returns" do
                    allow(school::Roll).to receive(:names).and_return([book, 1, 2])
                    allow(lesson).to receive(:receipt).and_return(Receipt.build(1))
                    allow(lesson).to receive(:grade).and_return(ready ? 1 : 2)
                  end
                RUBY

                expect(stubs.map { |stub| [stub.message, stub.klass, stub.returns.klass, stub.returns.elements] })
                  .to eq [["names", nil, "Array", %w[Book Integer]], ["receipt", nil, "unknown", []],
                          ["grade", nil, "unknown", []]]
              end

              it "describes a stub by the groups and the example around it, and by nothing that has ended" do
                stubs = stubs_in(<<~RUBY)
                  describe "outer" do
                    context "first" do
                      it("one") { allow(lesson).to receive(:a) }
                    end

                    context "second" do
                      it("two") { allow(lesson).to receive(:b) }
                    end

                    before { allow(lesson).to receive(:c) }
                  end
                RUBY

                expect(stubs.map { |stub| [stub.message, stub.description, stub.example_location] })
                  .to eq [["a", "outer first one", "spec/models/lesson_spec.rb:3"],
                          ["b", "outer second two", "spec/models/lesson_spec.rb:7"], ["c", "outer", nil]]
              end

              it "does not take a call that shares the name of a group or an example for one" do
                stubs = stubs_in(<<~RUBY)
                  it "bills" do
                    feature(double("flag", on?: true))
                    allow(scenario).to receive(:play)
                    allow(lesson).to receive(:title)
                  end
                RUBY

                expect(stubs.map { |stub| [stub.message, stub.description, stub.example_location] })
                  .to eq(%w[on? play title].map { |message| [message, "bills", "spec/models/lesson_spec.rb:1"] })
              end

              it "reads a stub whose receiver is not written yet" do
                unfinished = stubs_in("it \"waits\" do\n  allow().to receive(:title).and_return(1)\nend\n").first

                expect(unfinished).to have_attributes(message: "title", receiver: nil, klass: nil)
              end
            end

            it "marks a non-literal return as unknown with its source" do
              thing = stub("thing")
              expect(thing.klass).to be_nil
              expect(thing.returns).to be_unknown
              expect(stubs.find { |s| s.klass == "Scheduler" }.returns).not_to be_unknown
              expect(thing.returns.source).to eq "unknown_thing(1)"
            end
          end

          describe "#changed_methods",
                   mutant_expression: %w[RuntimeAnalysis::Query::Index::Static
                                         RuntimeAnalysis::Query::Index::Static::Changes] do
            def git(*args)
              quiet = { out: Platform.discard, err: Platform.discard }
              system("git", *args, chdir: @dir, **quiet) or raise "git #{args.join(" ")} failed"
            end

            before do
              git("init", "-q")
              git("-c", "user.email=t@t", "-c", "user.name=t", "add", ".")
              git("-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "base")
              path = File.join(@dir, "app", "billing", "checkout.rb")
              File.write(path, File.read(path).sub("def helper = 1", "def helper = 2"))
              File.write(File.join(@dir, "spec", "models", "enrollment_spec.rb"), "#{StaticFixture.spec}\n# touched\n")
            end

            it "names the methods whose lines a diff touched and the spec files that changed" do
              changes = static.changed_methods(since: "HEAD")

              expect(changes.methods).to eq ["Billing::Checkout#helper"]
              expect(changes.spec_files).to eq ["spec/models/enrollment_spec.rb"]
            end

            it "names files as the project does when the project is one directory of the repository" do
              static = described_class.new(Project.new(File.join(@dir, "app")), code_dirs: %w[billing])

              expect(static.changed_methods(since: "HEAD").methods).to eq ["Billing::Checkout#helper"]
            end

            it "reads a ref that shares its name with a directory" do
              git("tag", "app")

              expect(static.changed_methods(since: "app").methods).to eq ["Billing::Checkout#helper"]
            end

            let(:advice) do
              "--since needs git, and a repository that has the ref. A shallow clone may not have it: " \
                "fetch the full history (on GitHub Actions, fetch-depth: 0 for actions/checkout)."
            end

            def refusal
              static.changed_methods(since: "origin/main")
            rescue ArgumentError => e
              e.message
            end

            it "refuses a ref git does not know, in git's words and with what to do, and prints nothing itself" do
              said = nil

              expect { said = refusal }.not_to output.to_stderr_from_any_process
              expect(said).to eq "git could not diff against origin/main: fatal: bad revision 'origin/main' " \
                                 "(exit status 128)\n#{advice}"
            end

            it "refuses outside a repository with the first line git said, and not the usage after it" do
              FileUtils.rm_rf(File.join(@dir, ".git"))

              said = %r{\Agit could not diff against origin/main: [^\n]*not a git repository[^\n]*}i
              reason = /#{said} \(exit status \d+\)\n/

              expect(refusal).to match(reason).and end_with("\n#{advice}")
              expect(refusal.lines.size).to eq 2
            end

            it "refuses where there is no git to run" do
              path = ENV.fetch("PATH")
              ENV["PATH"] = @dir

              expect(refusal).to eq "git could not diff against origin/main: No such file or directory - git\n#{advice}"
            ensure
              ENV["PATH"] = path
            end

            it "refuses with an error a tool's caller is told as a mistake in what was asked" do
              expect { static.changed_methods(since: "origin/main") }.to raise_error(ArgumentError)
            end
          end
        end

        RSpec.describe Changes do
          it "counts a changed spec as a spec file wherever it lives" do
            hunks = [["app/billing/checkout_spec.rb", 1, 2], ["app/billing/checkout.rb", 1, 1],
                     ["spec/x_spec.rb", 1, 1]]
            expect(described_class.spec_files(hunks, %w[spec])).to eq ["app/billing/checkout_spec.rb", "spec/x_spec.rb"]
          end

          it "counts any file under a spec directory once, and none under a directory that only starts like one" do
            hunks = [["spec/support/school.rb", 1, 1], ["spec/support/school.rb", 9, 9], ["specs/roll.rb", 1, 1],
                     ["test/support/term.rb", 1, 1]]

            expect(described_class.spec_files(hunks, %w[spec test]))
              .to eq %w[spec/support/school.rb test/support/term.rb]
          end

          it "reads the lines each hunk of a diff leaves changed, under the file it belongs to" do
            diff = <<~DIFF
              diff --git app/roll.rb app/roll.rb
              --- app/roll.rb
              +++ app/roll.rb
              @@ -3 +3 @@ class Roll
              -  def names = 1
              +  def names = 2
              @@ -7,0 +8,3 @@ class Roll
              +  def size = 3
              @@ -20,2 +22,0 @@ class Roll
              -  def gone = 4
              --- lib/term.rb
              +++ lib/term.rb
              @@ -12,2 +10 @@
              +  def weeks = 5
            DIFF

            expect(described_class.parse(diff.lines(chomp: true)))
              .to eq [["app/roll.rb", 3, 3], ["app/roll.rb", 8, 10], ["app/roll.rb", 22, 22], ["lib/term.rb", 10, 10]]
          end

          def method_at(identity, file, line, end_line)
            Method.new(identity: identity, file: file, line: line, end_line: end_line)
          end

          it "names a method once when a hunk of its own file reaches any of its lines" do
            methods = [method_at("Roll#names", "app/roll.rb", 3, 5), method_at("Roll#size", "app/roll.rb", 7, 9),
                       method_at("Roll#names", "app/roll.rb", 11, 12), method_at("Roll#all", "app/roll.rb", 14, 20),
                       method_at("Term#weeks", "lib/term.rb", 3, 5)]
            hunks = [["app/roll.rb", 5, 6], ["app/roll.rb", 10, 11], ["app/roll.rb", 16, 17]]

            expect(described_class.touched(hunks, methods)).to eq %w[Roll#names Roll#all]
          end
        end
      end
    end
  end
end
