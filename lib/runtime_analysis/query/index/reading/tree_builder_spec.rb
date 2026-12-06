# frozen_string_literal: true

require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        RSpec.describe TreeBuilder, mutant_expression: %w[RuntimeAnalysis::Query::Index::Reading::TreeBuilder*
                                                          RuntimeAnalysis::Query::Index::Reading::Tree*
                                                          RuntimeAnalysis::Query::Index::Reading::Node*] do
          def frame(name, klass = "K")
            Frame.new(klass, false, name, "k.rb", 1)
          end

          def call(step, container, callee, uuid: "1-1")
            Reading.row(:call, uuid: uuid, step: step, call_file: "k.rb", call_line: step, container: container,
                               callee: callee, tier: 1, argc: nil, receiver_oid: nil, args: [])
          end

          let(:main) { Frame.new(MAIN, false, MAIN, "k.rb", 1) }

          it "nests by container match when there are no exit rows" do
            builder = described_class.new
            builder << call(1, main, frame("a")) << call(2, frame("a"), frame("b")) << call(3, frame("b"), frame("c"))
            builder << call(4, frame("a"), frame("d"))

            tree = builder.trees.first
            expect(tree.roots.map(&:step)).to eq [1]
            expect(tree.by_step(3).depth).to eq 2
            expect(tree.by_step(4).parent.step).to eq 1
            expect(tree.by_step(2).container).to eq frame("a")
            expect(tree.by_step(1).children.map(&:step)).to eq [2, 4]
            expect(tree.by_step(1).last_step).to eq 4
            expect(tree.depth).to eq 3
          end

          it "closes frames on RETURN and UNWIND rows and keys KWARGS to the call" do
            builder = described_class.new
            builder << call(1, main, frame("a")) << call(2, frame("a"), frame("a"))
            builder << Reading.row(:kwargs, uuid: "1-1", step: 2, tier: 2, kw_argc: 1, kwargs: [])
            builder << Reading.row(:return, uuid: "1-1", step: 2, klass: "Integer", oid: 3, elements: [])
            builder << call(3, frame("a"), frame("b"))
            builder << Reading.row(:unwind, uuid: "1-1", step: 3, klass: "RuntimeError")

            tree = builder.trees.first
            expect(tree.by_step(2).parent.step).to eq 1
            expect(tree.by_step(2).kwargs.kw_argc).to eq 1
            expect(tree.by_step(2)).to be_returned.and have_attributes(raised?: false, return_klass: "Integer")
            expect(tree.by_step(3).parent.step).to eq 1
            expect(tree.by_step(3)).to be_raised.and have_attributes(returned?: false, return_klass: nil)
          end

          it "closes the calls still open under one that returns" do
            builder = described_class.new
            builder << call(1, main, frame("a")) << call(2, frame("a"), frame("a")) << call(3, frame("a"), frame("c"))
            builder << Reading.row(:return, uuid: "1-1", step: 2, klass: "Integer", oid: 3, elements: [])
            builder << call(4, frame("a"), frame("b"))

            expect(builder.trees.first.by_step(4).parent.step).to eq 1
          end

          it "starts over when a call returns that a later call had already closed" do
            builder = described_class.new
            builder << call(1, main, frame("a")) << call(2, frame("a"), frame("b")) << call(3, frame("a"), frame("c"))
            builder << Reading.row(:return, uuid: "1-1", step: 2, klass: "Integer", oid: 3, elements: [])
            builder << call(4, frame("a"), frame("d"))

            expect(builder.trees.first.roots.map(&:step)).to eq [1, 4]
          end

          it "stretches every ancestor to the last step made under it" do
            builder = described_class.new
            builder << call(1, main, frame("a")) << call(2, frame("a"), frame("b")) << call(3, frame("b"), frame("c"))

            expect(builder.trees.first.nodes.map(&:last_step)).to eq [3, 3, 3]
          end

          it "keys the name a method_missing was asked for to its call" do
            builder = described_class.new
            builder << call(1, main, frame("a")) << call(2, frame("a"), frame("method_missing"))
            builder << Reading.row(:answered, uuid: "1-1", step: 2, name: "payload_type")

            tree = builder.trees.first
            expect(tree.by_step(2).answered_for).to eq "payload_type"
            expect(tree.by_step(1).answered_for).to be_nil
          end

          it "lists the requests and jobs that ran inside a tree, each once, in the order they ran" do
            builder = described_class.new
            builder << call(1, main, frame("a"))
            ["POST /books", "RenewalJob#perform", "POST /books"].each do |identity|
              builder << Reading.row(:inner_entry, uuid: "1-1", identity: identity)
            end
            builder << Reading.row(:inner_entry, uuid: "1-2", identity: "GET /shelves")

            expect(builder.trees.map(&:inner_entries)).to eq [["POST /books", "RenewalJob#perform"], ["GET /shelves"]]
          end

          it "joins what a probe recorded of a call to that call, and leaves the others with nothing" do
            builder = described_class.new
            builder << call(1, main, frame("a")) << call(2, frame("a"), frame("b"))
            builder << Reading.row(:value, uuid: "1-1", step: 2, role: 0, key: 0, print: [false, 812])
            builder << Reading.row(:value, uuid: "1-1", step: 2, role: 3, key: 0, print: [true, 44])
            builder << Reading.row(:value, uuid: "1-1", step: 2, role: 1, key: 1, print: [true, 7])
            builder << Reading.row(:value, uuid: "1-1", step: 2, role: 2, key: "weeks", print: [true, 5])
            builder << Reading.row(:value, uuid: "1-1", step: 9, role: 3, key: 0, print: [true, 45])
            builder << Reading.row(:value, uuid: "1-7", step: 2, role: 3, key: 0, print: [true, 46])

            tree = builder.trees.first
            expect(tree.by_step(2).values).to have_attributes(receiver: [false, 812], return: [true, 44],
                                                              args: [[false, 0], [true, 7]],
                                                              kwargs: [["weeks", [true, 5]]])
            expect(tree.by_step(1).values).to be_nil
            expect(builder.trees.size).to eq 1
          end

          it "keeps trees apart by uuid and stamps the entry point" do
            builder = described_class.new
            builder << Reading.row(:entry, uuid: "1-2", identity: "spec/a_spec.rb:3")
            builder << call(1, main, frame("a")) << call(1, main, frame("z"), uuid: "1-2")

            trees = builder.trees
            expect(trees.map(&:uuid)).to contain_exactly("1-1", "1-2")
            expect(trees.find { |t| t.uuid == "1-2" }).to be_spec
            expect(trees.find { |t| t.uuid == "1-1" }).to have_attributes(spec?: false, run?: false)
          end

          it "names the classes a tree's calls were made on, each once and in call order" do
            builder = described_class.new
            builder << call(1, main, frame("a")) << call(2, frame("a"), frame("b", "L")) << call(3, main, frame("c"))

            expect(builder.trees.first.classes).to eq %w[K L]
          end

          describe "calls that carry a path" do
            def path(id, parent, name)
              Path.new(id, parent, frame(name), "k.rb", id)
            end

            def path_call(step, path, uuid: "1-1")
              Reading.row(:call, uuid: uuid, step: step, call_file: "k.rb", call_line: step, callee: path.callee,
                                 container: path.container("k.rb", step), tier: 1, argc: nil, receiver_oid: nil,
                                 args: [], path: path)
            end

            let(:a) { path(1, nil, "a") }
            let(:b) { path(2, a, "b") }
            let(:c) { path(3, b, "c") }
            let(:d) { path(4, a, "d") }

            it "nests each call under the open call its path names as parent" do
              builder = described_class.new
              builder << path_call(1, a) << path_call(2, b) << path_call(3, c) << path_call(4, d)

              tree = builder.trees.first
              expect(tree.roots.map(&:step)).to eq [1]
              expect(tree.by_step(3).parent.step).to eq 2
              expect(tree.by_step(4).parent.step).to eq 1
            end

            it "adds the ancestors a path names when the recorder wrote no row for them" do
              builder = described_class.new
              builder << path_call(6, c)

              node = builder.trees.first.by_step(6)
              expect([node.parent.method_identity, node.parent.parent.method_identity]).to eq %w[K#b K#a]
              expect(node.parent.parent.parent).to be_nil
            end

            it "marks the ancestors it added as inferred, and orders them just before the call" do
              builder = described_class.new
              builder << path_call(6, c)

              inferred = builder.trees.first.nodes.select { |node| node.call.inferred }
              expect(inferred.map(&:method_identity)).to eq %w[K#a K#b]
              expect(inferred.map(&:step)).to all(be_between(5, 6).exclusive)
              expect(inferred.map(&:step)).to eq inferred.map(&:step).sort.uniq
            end

            it "gives an ancestor it added the call site and caller its path names, and no values" do
              builder = described_class.new
              builder << path_call(6, c)

              outer, inner = builder.trees.first.nodes.first(2).map(&:call)
              expect(outer).to have_attributes(call_file: "k.rb", call_line: 1, tier: 1, args: [], path: a,
                                               container: Frame.new(MAIN, false, MAIN, "k.rb", 1))
              expect(inner).to have_attributes(call_line: 2, container: frame("a"), path: b)
            end

            it "starts a new root for a path with no caller while another root is open" do
              builder = described_class.new
              builder << path_call(1, a) << path_call(2, path(5, nil, "e"))

              expect(builder.trees.first.roots.map(&:step)).to eq [1, 2]
            end

            it "closes an open call the next path does not go through, even at the same depth" do
              builder = described_class.new
              builder << path_call(1, a) << path_call(2, b) << path_call(3, path(6, d, "f"))

              tree = builder.trees.first
              expect(tree.nodes.map(&:method_identity)).to eq %w[K#a K#b K#d K#f]
              expect(tree.by_step(3).parent.parent).to be(tree.by_step(1))
            end

            it "adds no ancestor twice when a call returns under one that never did" do
              builder = described_class.new
              builder << path_call(1, a) << path_call(2, b) << path_call(3, c)
              builder << Reading.row(:return, uuid: "1-1", step: 2, klass: "Integer", oid: 3, elements: [])
              builder << path_call(4, d)

              tree = builder.trees.first
              expect(tree.nodes.map(&:method_identity)).to eq %w[K#a K#b K#c K#d]
              expect(tree.by_step(4).parent).to be(tree.by_step(1))
            end

            it "hangs a later call on the ancestors already added when its path shares them" do
              builder = described_class.new
              builder << path_call(3, c) << path_call(5, d)

              tree = builder.trees.first
              expect(tree.roots.length).to eq 1
              expect(tree.by_step(5).parent).to be(tree.by_step(3).parent.parent)
            end
          end

          it "closes a call that returns under one still open, and leaves its caller open" do
            builder = described_class.new
            builder << call(1, main, frame("a")) << call(2, frame("a"), frame("b")) << call(3, frame("b"), frame("c"))
            builder << Reading.row(:return, uuid: "1-1", step: 2, klass: "Integer", oid: 3, elements: [])
            builder << call(4, frame("a"), frame("d"))

            tree = builder.trees.first
            expect(tree.roots.map(&:step)).to eq [1]
            expect(tree.by_step(4).parent.step).to eq 1
          end

          it "ignores exit rows for a call it never saw" do
            builder = described_class.new
            builder << Reading.row(:return, uuid: "1-1", step: 9, klass: "Integer", oid: 3, elements: [])
            expect(builder.trees).to eq []
          end

          it "ignores keyword and method_missing rows for a call it never saw" do
            builder = described_class.new
            builder << call(1, main, frame("a"))
            builder << Reading.row(:kwargs, uuid: "1-1", step: 9, tier: 2, kw_argc: 1, kwargs: [])
            builder << Reading.row(:answered, uuid: "1-1", step: 9, name: "payload_type")

            expect(builder.trees.first.nodes.map(&:step)).to eq [1]
            expect(builder.trees.first.by_step(1)).to have_attributes(kwargs: nil, answered_for: nil)
          end
        end
      end
    end
  end
end
