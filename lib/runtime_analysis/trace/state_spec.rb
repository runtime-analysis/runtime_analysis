# frozen_string_literal: true

require "runtime_analysis/trace/state"

module RuntimeAnalysis
  module Trace
    RSpec.shared_examples "a call-tree state" do
      subject(:state) { described_class.new }

      let(:outer) { [:outer] }
      let(:inner) { [:inner] }

      describe "#enter" do
        it "mints a uuid on the first call and numbers steps from 1" do
          uuid, step = state.enter(outer)
          expect(uuid).to be_an(Integer)
          expect(step).to eq 1
        end

        it "keeps one uuid and increments the step within a call tree" do
          first_uuid, = state.enter(outer)
          same_uuid, step = state.enter(inner)
          expect(same_uuid).to eq first_uuid
          expect(step).to eq 2
        end
      end

      it "folds an Integer frame in as it is, the same way whichever side folds it" do
        state.enter(7)
        first = state.path_hash
        state.enter(11)

        expect([first, state.path_hash]).to eq [7, 7_000_030]
      end

      it "keeps the route a machine integer whatever a frame's own hash is" do
        state.enter(Class.new { def hash = -1 }.new)

        expect(state.path_hash).to eq((1 << 62) - 1)
      end

      it "counts how many calls deep into a gem it is, and goes back as each call leaves" do
        state.enter([:app])
        state.enter([:gem], gem: true)
        state.enter([:deeper], gem: true)
        deep = state.gem_run
        state.leave
        back = [state.gem_run, state.enter([:app_callback]) && state.gem_run]
        2.times { state.leave }

        expect([deep, *back, state.gem_run]).to eq [2, 1, 0, 0]
      end

      it "takes no option but gem:" do
        expect { state.enter(outer, depth: 1) }.to raise_error(ArgumentError)
        expect(state).to be_idle
      end

      describe "#capture" do
        it "is capturing only inside the block, even when the block raises" do
          expect(state.capturing?).to be false
          expect do
            state.capture do
              expect(state.capturing?).to be true
              raise "boom"
            end
          end.to raise_error("boom")
          expect(state.capturing?).to be false
        end
      end

      describe "unwinding a tree" do
        it "says whether a call into a gem is still within reach of the app's own code" do
          state = described_class.new
          expect(state.within?(1)).to be false

          state.enter([:app])
          expect(state.within?(1)).to be true

          state.enter([:gem], gem: true)
          expect([state.within?(1), state.within?(2)]).to eq [false, true]

          state.enter([:app_callback])
          expect(state.within?(1)).to be true

          2.times { state.leave }
          expect(state.within?(1)).to be true
        end

        it "starts a fresh uuid once the stack returns to the top" do
          first_uuid, = state.enter(outer)
          state.leave

          second_uuid, step = state.enter(outer)
          expect(second_uuid).not_to eq first_uuid
          expect(step).to eq 1
        end

        it "only rolls when the outermost call returns, not an inner one" do
          root_uuid, = state.enter(outer)
          state.enter(inner)
          state.leave

          same_uuid, step = state.enter(inner)
          expect(same_uuid).to eq root_uuid
          expect(step).to eq 3
        end

        it "tolerates an extra leave without raising or corrupting the next tree" do
          state.enter(outer)
          state.leave
          expect { state.leave }.not_to raise_error

          uuid, step = state.enter(outer)
          expect(uuid).to be_an(Integer)
          expect(step).to eq 1
        end
      end

      describe "#first_record?" do
        it "is true once per tree" do
          state.enter(outer)
          state.enter(inner)

          expect([state.first_record?, state.first_record?]).to eq [true, false]
        end

        it "is true again in the next tree" do
          state.enter(outer)
          state.first_record?
          state.leave
          state.enter(outer)

          expect(state.first_record?).to be true
        end
      end

      describe "#entry_point" do
        it "defaults to nil" do
          expect(state.entry_point).to be_nil
        end

        it "holds the host-set identity for the current sequence of trees" do
          state.entry_point = "spec/foo_spec.rb:42"
          expect(state.entry_point).to eq "spec/foo_spec.rb:42"
        end

        it "survives a tree unwinding, so every tree in one unit of work shares it" do
          state.entry_point = "spec/foo_spec.rb:42"
          state.enter(outer)
          state.leave

          expect(state.entry_point).to eq "spec/foo_spec.rb:42"
        end
      end

      describe "#inner_entry" do
        it "defaults to nil" do
          expect(state.inner_entry).to be_nil
        end

        it "holds the request or job running inside the entry point, across trees" do
          state.inner_entry = "GET /books (BooksController#index)"
          state.enter(outer)
          state.leave

          expect(state.inner_entry).to eq "GET /books (BooksController#index)"
        end
      end

      describe "#tree" do
        it "is nil with no tree in flight, before the first call and after the root has left" do
          before = state.tree
          state.enter(outer)
          state.leave

          expect([before, state.tree]).to eq [nil, nil]
        end

        it "is the number of the tree in flight" do
          uuid, = state.enter(outer)
          state.enter(inner)

          expect(state.tree).to eq uuid
        end
      end

      describe "#path_hash" do
        it "changes as calls nest and restores the prefix when a call leaves" do
          state.enter(outer)
          top = state.path_hash
          state.enter(inner)
          expect(state.path_hash).not_to eq top

          state.leave
          expect(state.path_hash).to eq top
        end

        it "is identical for the same sequence of frames" do
          state.enter(outer)
          state.enter(inner)
          first = state.path_hash

          state.leave
          state.leave
          state.enter(outer)
          state.enter(inner)
          expect(state.path_hash).to eq first
        end

        it "differs for a different callee at the same depth" do
          state.enter(outer)
          state.enter(inner)
          with_inner = state.path_hash

          state.leave
          state.enter([:other])
          expect(state.path_hash).not_to eq with_inner
        end
      end

      describe "#parent_hash" do
        it "is nil with no call in flight" do
          expect(state.parent_hash).to be_nil
        end

        it "is 0 at the top of a tree" do
          state.enter(outer)
          expect(state.parent_hash).to eq 0
        end

        it "is the caller's path hash once a call nests" do
          state.enter(outer)
          top = state.path_hash
          state.enter(inner)

          expect(state.parent_hash).to eq top
        end
      end

      describe "#idle?" do
        it "is true before a tree's first call and after its root has left" do
          expect(state).to be_idle
          state.enter(outer)
          state.enter(inner)
          state.leave
          expect(state).not_to be_idle

          state.leave
          expect(state).to be_idle
        end
      end

      describe "#depth" do
        it "counts the calls in flight" do
          expect(state.depth).to eq 0
          state.enter(outer)
          state.enter(inner)
          expect(state.depth).to eq 2

          state.leave
          expect(state.depth).to eq 1
        end
      end

      it "keeps the path hash a machine integer however deep the calls nest" do
        200.times { |depth| state.enter([:frame, depth]) }

        expect(state.path_hash).to be_between(0, (1 << 62) - 1)
      end

      it "mints monotonically increasing uuids across trees" do
        n1 = state.enter(outer).first
        state.leave
        n2 = state.enter(outer).first
        expect(n2).to be > n1
      end
    end

    RSpec.describe State do
      include_examples "a call-tree state"

      describe ".current" do
        it "memoizes one state per fiber" do
          expect(described_class.current).to be(described_class.current)
        end

        it "is fiber-local: a separate fiber gets its own state" do
          outer_state = described_class.current
          inner_state = Fiber.new { Fiber.yield(described_class.current) }.resume
          expect(inner_state).not_to be(outer_state)
        end
      end

      it "tells ObjectSpace of the stack it has grown as well as itself", :extension do
        require "objspace"
        state = described_class.new
        idle = ObjectSpace.memsize_of(state)
        100.times { |depth| state.enter([:frame, depth]) }

        expect(idle).to be_positive
        expect(ObjectSpace.memsize_of(state) - idle).to be >= 100 * 16
      end
    end

    RSpec.describe Pure.state, mutant_expression: "RuntimeAnalysis::Trace::Pure::State*" do
      include_examples "a call-tree state"

      it "folds in the low 40 bits of the route so far, so that the product stays a machine integer" do
        state = described_class.new
        state.enter((1 << 61) + (1 << 40) + 5)
        state.enter(3)

        expect(state.path_hash).to eq 5_000_012
      end
    end
  end
end
