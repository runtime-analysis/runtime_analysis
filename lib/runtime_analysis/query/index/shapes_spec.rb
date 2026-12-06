# frozen_string_literal: true

require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      RSpec.describe Shapes do
        describe "on the recorded fixture" do
          subject(:shapes) { described_class.new(Graph.load(RecordedFixture.dir)) }

          it "reads a return value's classes and the messages later sent to it in the same tree" do
            shape = shapes.return_shape("Fx::Enrollment#curriculum")

            expect(shape.classes).to eq("Fx::Curriculum" => 9)
            expect(shape.message_names).to include("unlocked_for", "books", "next_after")
            expect(shape.spec_calls).to eq 1
            expect(shape.run_calls).to eq 8
          end

          it "counts nil returns" do
            shape = shapes.return_shape("Fx::Curriculum#next_after")
            expect(shape.nil_count).to eq 1
            expect(shape.messages).to be_empty
          end

          it "reads an argument's classes and the messages the callee sent it" do
            shape = shapes.argument_shape("Fx::Report#summary_line", 0)

            expect(shape.classes).to eq("Fx::Book" => 6)
            expect(shape.messages).to eq("title" => 6, "weeks" => 6)
            expect(shape.run_calls).to eq 6
            expect(shape.spec_calls).to eq 0
          end

          it "reads a keyword argument's shape" do
            shape = shapes.kwarg_shape("Fx::Book#initialize", "weeks")
            expect(shape.classes).to eq("Integer" => 2)
          end

          context "for the calls one method made" do
            let(:graph) { Graph.load(RecordedFixture.dir) }

            def made_by(identity, name)
              graph.nodes_of(identity).flat_map(&:children).select { |call| call.callee.name == name }
            end

            it "reads what those calls returned" do
              expect(shapes.returns_of(made_by("Fx::Scheduler#advance", "next_after")).classes).to eq("NilClass" => 1)
            end

            it "reads what those calls were given" do
              given = shapes.arguments_of(made_by("Fx::Curriculum#unlocked_for", "eligible?"), 0)

              expect(given.classes.keys).to eq ["Fx::Book"]
            end

            it "reads what those calls were made on" do
              receivers = shapes.receivers_of(made_by("Fx::Enrollment#unlock_next", "unlocked_for"))

              expect(receivers.classes.keys).to eq ["Fx::Curriculum"]
            end
          end

          it "keeps who sent each later message" do
            senders = shapes.return_shape("Fx::Enrollment#curriculum").senders

            expect(senders.keys).to include(["Fx::Curriculum#unlocked_for", "Fx::Enrollment#unlock_next"])
          end

          it "reads what a returned Array held for calls picked by the asker too" do
            graph = Graph.load(RecordedFixture.dir)
            made = graph.nodes_of("Fx::Enrollment#unlock_next").flat_map(&:children)

            held = shapes.returns_of(made.select { |call| call.callee.name == "unlocked_for" }).elements

            expect(held.classes.keys).to eq ["Fx::Book"]
          end

          it "adds two shapes into one" do
            both = shapes.return_shape("Fx::Curriculum#next_after").merge(shapes.return_shape("Fx::Report#summary_line"))

            expect(both.classes).to eq("NilClass" => 1, "String" => 6)
            expect(both.calls).to eq 7
          end

          it "leaves the later messages out when asked for classes alone, which is all a type needs" do
            classes_only = described_class.classes_only(Graph.load(RecordedFixture.dir))
            shape = classes_only.return_shape("Fx::Enrollment#curriculum")

            expect(shape.classes).to eq("Fx::Curriculum" => 9)
            expect(shape.messages).to be_empty
            expect(shape.senders).to be_empty
          end

          it "returns an empty shape for a method with no returns recorded" do
            expect(shapes.return_shape("Nope#x")).to be_empty
          end
        end

        describe "on calls written by hand" do
          subject(:shapes) { described_class.new(graph) }

          let(:graph) { Graph.new(instance_double(Reading, trees: Reading.trees(rows))) }
          let(:main) { Reading.row(:frame, MAIN, false, MAIN, "k.rb", 1) }
          let(:serve) { Reading.row(:frame, "K", false, "serve", "k.rb", 1) }
          let(:print) { Reading.row(:frame, "K", false, "print", "k.rb", 9) }
          let(:build) { Reading.row(:frame, "K", true, "build", "k.rb", 20) }
          let(:keywords) { [Reading.row(:kwarg, "note", "String", 70), Reading.row(:kwarg, "book", "Book", 61)] }

          let(:rows) do
            [
              call(1, main, on("Book", "title"), 60),
              call(2, main, serve, 1, [Reading.row(:arg, "Book", 60)]),
              Reading.row(:kwargs, uuid: "1-1", step: 2, tier: 3, kw_argc: 2, kwargs: keywords),
              call(3, serve, on("Book", "title"), 60),
              call(4, serve, on("Book", "pages"), 61),
              call(5, serve, on("Receipt", "total"), 80),
              Reading.row(:return, uuid: "1-1", step: 2, klass: "Receipt", oid: 80, elements: []),
              call(6, main, print, 2),
              call(7, print, on("Book", "title"), 60),
              call(8, print, on("Receipt", "total"), 80),
              call(9, print, on("K", "close"), 1),
              call(10, main, build, 3)
            ]
          end

          def on(klass, name)
            Reading.row(:frame, klass, false, name, "k.rb", 30)
          end

          def call(step, container, callee, receiver_oid, args = [])
            Reading.row(:call, uuid: "1-1", step: step, call_file: "k.rb", call_line: step, container: container,
                               callee: callee, tier: 3, argc: args.size, receiver_oid: receiver_oid, args: args)
          end

          def nodes(*identities)
            identities.flat_map { |identity| graph.nodes_of(identity) }
          end

          it "counts for an argument only what its callee sent it while the call ran, and who sent it" do
            shape = shapes.argument_shape("K#serve", 0)

            expect(shape.classes).to eq("Book" => 1)
            expect(shape.messages).to eq("title" => 1)
            expect(shape.senders).to eq(["Book#title", "K#serve"] => 1)
          end

          it "counts for a keyword what its callee sent the value given under that name" do
            shape = shapes.kwarg_shape("K#serve", "book")

            expect([shape.classes, shape.messages]).to eq [{ "Book" => 1 }, { "pages" => 1 }]
          end

          it "counts for a return value only what it was sent once its call was over, and who sent it" do
            shape = shapes.return_shape("K#serve")

            expect(shape.classes).to eq("Receipt" => 1)
            expect(shape.messages).to eq("total" => 1)
            expect(shape.senders).to eq(["Receipt#total", "K#print"] => 1)
          end

          it "leaves out the calls that returned nothing, or were not given the argument or the keyword" do
            picked = nodes("K#serve", "K#print")

            expect(shapes.returns_of(picked).classes).to eq("Receipt" => 1)
            expect(shapes.arguments_of(picked, 0).classes).to eq("Book" => 1)
            expect(shapes.keywords_of(picked, "book").classes).to eq("Book" => 1)
          end

          it "reads the instances calls were made on, and what each was sent once its call was over" do
            receivers = shapes.receivers_of(nodes("K#serve", "K.build"))

            expect([receivers.classes, receivers.messages]).to eq [{ "K" => 1 }, { "close" => 1 }]
          end

          it "finds the calls made on an object after one step, and up to another when one is given" do
            tree = graph.nodes_of("K#serve").first.tree

            expect(shapes.messages_to(tree, 60, after: 1).map(&:step)).to eq [3, 7]
            expect(shapes.messages_to(tree, 60, after: 0, before: 3).map(&:step)).to eq [1, 3]
          end
        end

        describe "elements of a returned Array" do
          def frame(name, klass = "K")
            Reading.row(:frame, klass, false, name, "k.rb", 1)
          end

          def call(step, container, callee, receiver_oid: nil, args: [])
            Reading.row(:call, uuid: "1-1", step: step, call_file: "k.rb", call_line: step, container: container,
                               callee: callee, tier: 3, argc: 0, receiver_oid: receiver_oid, args: args)
          end

          it "reads no later messages for a value recorded without an identity" do
            main = Reading.row(:frame, MAIN, false, MAIN, "k.rb", 1)
            rows = []
            rows << call(1, main, frame("summary_line"), args: [Reading.row(:arg, "Book", nil)])
            rows << call(2, frame("summary_line"), frame("title", "Book"))
            recording = instance_double(Reading, trees: Reading.trees(rows))

            shape = described_class.new(Graph.new(recording)).argument_shape("K#summary_line", 0)

            expect(shape.classes).to eq("Book" => 1)
            expect(shape.messages).to be_empty
          end

          it "reads no later messages for a number or a Symbol, whose id is written as 0, as no identity" do
            main = Reading.row(:frame, MAIN, false, MAIN, "k.rb", 1)
            rows = []
            rows << call(1, main, frame("refund"), args: [Reading.row(:arg, "Integer", 0)])
            rows << call(2, frame("refund"), frame("to_money", "Integer"), receiver_oid: 0)
            recording = instance_double(Reading, trees: Reading.trees(rows))

            shape = described_class.new(Graph.new(recording)).argument_shape("K#refund", 0)

            expect(shape.classes).to eq("Integer" => 1)
            expect(shape.messages).to be_empty
          end

          it "follows each element's oid to the messages sent to it after the call" do
            main = Reading.row(:frame, MAIN, false, MAIN, "k.rb", 1)
            rows = []
            rows << call(1, main, frame("unlock_next"), receiver_oid: 1)
            rows << call(2, frame("unlock_next"), frame("unlocked_for", "C"), receiver_oid: 2)
            rows << Reading.row(:return, uuid: "1-1", step: 2, klass: "Array", oid: 50,
                                         elements: [Reading.row(:arg, "Book", 60), Reading.row(:arg, "Book", 61)])
            rows << call(3, frame("unlock_next"), frame("unlocked?", "Book"), receiver_oid: 60)
            rows << call(4, frame("unlock_next"), frame("unlocked?", "Book"), receiver_oid: 61)
            rows << call(5, frame("unlock_next"), frame("title", "Book"), receiver_oid: 61)
            recording = instance_double(Reading, trees: Reading.trees(rows))

            shape = described_class.new(Graph.new(recording)).return_shape("C#unlocked_for")

            expect(shape.classes).to eq("Array" => 1)
            expect(shape.messages).to be_empty
            expect(shape.elements.classes).to eq("Book" => 2)
            expect(shape.elements.messages).to eq("unlocked?" => 2, "title" => 1)
          end
        end
      end

      class Shapes
        RSpec.describe Shape do
          def shape(classes: {}, spec_calls: 0, run_calls: 0, **rest)
            described_class.new(classes: classes, spec_calls: spec_calls, run_calls: run_calls, **rest)
          end

          it "counts the calls specs made and the calls runs made as one figure" do
            expect(shape(spec_calls: 2, run_calls: 3).calls).to eq 5
          end

          it "says how often the value was nil, which is never for a class list without NilClass" do
            expect(shape(classes: { "NilClass" => 4, "Book" => 1 }).nil_count).to eq 4
            expect(shape(classes: { "Book" => 1 }).nil_count).to eq 0
          end

          it "names the classes seen and the messages sent, without their counts" do
            seen = shape(classes: { "Book" => 2, "NilClass" => 1 }, messages: { "title" => 3 })

            expect([seen.class_names, seen.message_names]).to eq [%w[Book NilClass], %w[title]]
          end

          it "is empty until a class has been seen" do
            expect([shape.empty?, shape(classes: { "Book" => 1 }).empty?]).to eq [true, false]
          end

          context "when two become one" do
            def merged(left, right) = shape(**left).merge(shape(**right))

            it "adds the calls of each kind" do
              both = merged({ spec_calls: 2, run_calls: 10 }, { spec_calls: 3, run_calls: 40 })

              expect([both.spec_calls, both.run_calls]).to eq [5, 50]
            end

            it "adds the counts of a class, a message or a sender both saw, and keeps what one saw alone" do
              left = { classes: { "Book" => 2 }, messages: { "title" => 5 }, senders: { "title" => 7, "isbn" => 1 } }
              right = { classes: { "Book" => 3, "Path" => 1 }, messages: { "title" => 4 }, senders: { "title" => 2 } }
              both = merged(left, right)

              expect(both.classes).to eq("Book" => 5, "Path" => 1)
              expect(both.messages).to eq("title" => 9)
              expect(both.senders).to eq("title" => 9, "isbn" => 1)
            end

            it "has no messages or senders when neither side looked for them" do
              both = merged({}, {})

              expect([both.messages, both.senders]).to eq [{}, {}]
            end

            it "keeps what a Hash holds, and under what: both sides together, or the one that looked inside" do
              hash = ->(keys, elements) { shape(classes: { "Hash" => 1 }, keys: keys, elements: elements) }
              inside = ->(name) { shape(classes: { name => 1 }) }

              both = hash.call(inside.call("Integer"), nil).merge(hash.call(inside.call("String"), inside.call("Path")))

              expect(both.keys.classes).to eq("Integer" => 1, "String" => 1)
              expect(both.elements.classes).to eq("Path" => 1)
            end

            it "holds nothing inside when neither side did" do
              both = merged({}, {})

              expect([both.keys, both.elements]).to eq [nil, nil]
            end

            it "is worked out only when both were, and observed as soon as one was" do
              worked_out = [[true, true], [true, false], [false, true]].map do |left, right|
                merged({ inferred: left }, { inferred: right }).inferred
              end

              expect(worked_out).to eq [true, false, false]
            end
          end
        end
      end
    end
  end
end
