# frozen_string_literal: true

require "runtime_analysis/trace/recorder"
require "runtime_analysis/trace/novelty"
require "stringio"

module RuntimeAnalysis
  module Trace
    class FakeLogger
      attr_reader :calls, :returns, :kwargs, :unwinds, :entries, :answered, :inner_entries

      def initialize
        @calls = []
        @returns = []
        @kwargs = []
        @unwinds = []
        @entries = []
        @answered = []
        @inner_entries = []
      end

      def log_call(path:, **fields)
        @calls << fields.merge(path: path, **frame_fields(:called, path.frame),
                               **frame_fields(:container, container(path, fields)))
      end

      def container(path, fields)
        path.parent ? path.parent.frame : ["(main)", "(main)", fields[:call_file], fields[:call_line], false]
      end

      def frame_fields(role, frame)
        { "#{role}_class": frame[0], "#{role}_name": frame[1], "#{role}_file": frame[2],
          "#{role}_line": frame[3], "#{role}_class_method": frame[4] }
      end

      def log_return(**fields)
        @returns << fields
      end

      def log_kwargs(**fields)
        @kwargs << fields
      end

      def log_unwind(**fields)
        @unwinds << fields
      end

      def log_entry(**fields)
        @entries << fields
      end

      def log_inner_entry(**fields)
        @inner_entries << fields
      end

      def log_answered(**fields)
        @answered << fields
      end
    end

    class FakeHold
      attr_reader :began, :ended

      def initialize
        @began = []
        @ended = []
      end

      def tree_began(state) = @began << state
      def tree_ended(state, error) = @ended << [state, error]
    end

    class FailingHold < FakeHold
      def tree_ended(...)
        super
        raise NoMethodError, "a bug in the hold"
      end
    end

    class RecorderUser; end

    RSpec.describe Recorder, mutant_expression: "RuntimeAnalysis::Trace::Recorder*" do
      subject(:recorder) do
        described_class.new(registry: registry, inclusion: inclusion, logger: logger, capture: Capture.new(tier: 1))
      end

      let(:registry) { Installer.registry_after(nil) }
      let(:inclusion) { Inclusion.new(included: %w[app]) }
      let(:logger) { FakeLogger.new }
      let(:receiver) { Object.new }

      after { State.current.entry_point = nil }

      def register(name, class_method: false, file: "app/foo.rb", line: 3)
        registry.register(Object, name, class_method: class_method, file: file, line: line)
      end

      describe "what it answers for the rest of the tracer" do
        def missed
          @raised_on = __LINE__ + 1
          nil.upcase
        rescue NoMethodError => e
          e
        end

        it "names the class of a value without sending the value a message" do
          expect(described_class.class_names.of_value(BasicObject.new)).to eq "BasicObject"
        end

        it "says the file and line an exception was raised at" do
          expect(described_class.raise_site(missed)).to eq [__FILE__, @raised_on]
        end

        it "says the name an exception found missing and the class it was missing from" do
          expect(described_class.missing(missed)).to eq %w[upcase NilClass]
          expect(described_class.missing(RuntimeError.new("boom"))).to be_nil
        end

        it "gives the exception being raised, unless it is the one that was already being handled" do
          raise "boom"
        rescue RuntimeError => e
          expect(described_class.raised_since(nil)).to be e
          expect(described_class.raised_since(e)).to be_nil
        end
      end

      it "returns the block's value untraced when the file is excluded" do
        id = register(:foo, file: "vendor/foo.rb")
        expect(recorder.record(id, receiver) { 42 }).to eq 42
        expect(logger.calls).to be_empty
      end

      it "runs the block and returns its value when traced" do
        id = register(:foo)
        expect(recorder.record(id, receiver) { :ok }).to eq :ok
        expect(logger.calls.size).to eq 1
      end

      it "records the callee metadata from the registry entry" do
        id = register(:save, class_method: true, file: "app/user.rb", line: 9)
        recorder.record(id, RecorderUser.new) { nil }

        call = logger.calls.first
        expect(call).to include(
          called_class: "RuntimeAnalysis::Trace::RecorderUser", called_name: :save,
          called_class_method: true, called_file: "app/user.rb", called_line: 9
        )
      end

      it "files a module method the class extended as that class's class method" do
        id = register(:build)
        recorder.record(id, RecorderUser) { nil }

        expect(logger.calls.first).to include(called_class: "RuntimeAnalysis::Trace::RecorderUser",
                                              called_class_method: true)
      end

      it "passes a wrapped method through untraced when the recorder itself calls it" do
        is_a_id = register(:is_a?)
        rec = recorder
        klass = Class.new(RecorderUser) { define_method(:is_a?) { |mod| rec.record(is_a_id, self) { super(mod) } } }

        recorder.record(register(:outer), klass.new) { nil }

        expect(logger.calls.map { |call| call[:called_name] }).to eq [:outer]
      end

      it "records nothing of a wrapped method the novelty gate calls while it is asked" do
        asked = register(:asked)
        rec = nil
        gate = Class.new { define_method(:record?) { |_route| rec.record(asked, self) { true } } }.new
        rec = described_class.new(registry: registry, inclusion: inclusion, logger: logger,
                                  capture: Capture.new(tier: 1, novelty: gate))

        rec.record(register(:outer), receiver) { nil }

        expect(logger.calls.map { |call| call[:called_name] }).to eq [:outer]
      end

      it "records nothing of a wrapped method the sink calls while it writes a return" do
        noted = register(:noted)
        rec = described_class.new(registry: registry, inclusion: inclusion, logger: logger,
                                  capture: Capture.new(tier: 3))
        allow(logger).to receive(:log_return).and_wrap_original do |original, **fields|
          rec.record(noted, receiver) { nil }
          original.call(**fields)
        end

        rec.record(register(:outer), receiver) { nil }

        expect(logger.calls.map { |call| call[:called_name] }).to eq [:outer]
      end

      it "resolves the class of a plain receiver" do
        id = register(:foo)
        recorder.record(id, RecorderUser.new) { nil }
        expect(logger.calls.first).to include(called_class: "RuntimeAnalysis::Trace::RecorderUser")
      end

      it "numbers steps and shares one uuid within a call tree" do
        outer = register(:outer)
        inner = register(:inner)

        recorder.record(outer, receiver) do
          recorder.record(inner, receiver) { nil }
        end

        outer_call, inner_call = logger.calls
        expect(outer_call[:step]).to eq 1
        expect(inner_call[:step]).to eq 2
        expect(inner_call[:stack_uuid]).to eq outer_call[:stack_uuid]
      end

      it "links a nested call's path to its caller's" do
        outer = register(:outer, file: "app/a.rb", line: 1)
        inner = register(:inner, file: "app/b.rb", line: 2)

        recorder.record(outer, receiver) do
          recorder.record(inner, receiver) { nil }
        end

        expect(logger.calls.last[:path].parent.frame).to eq ["Object", :outer, "app/a.rb", 1, false]
      end

      it "keeps on a path the line its route was first called from" do
        id = register(:foo)
        recorder.record(id, receiver) { nil }
        path = logger.calls.first[:path]

        expect([path.call_file, path.call_line]).to eq logger.calls.first.values_at(:call_file, :call_line)
        expect(path.call_line).to be_an(Integer)
      end

      it "tells a call on one class from a call on another, though one method answers both" do
        id = register(:foo)
        recorder.record(id, RecorderUser.new) { nil }
        recorder.record(id, Object.new) { nil }

        expect(logger.calls.map { |call| call[:called_class] }).to eq ["RuntimeAnalysis::Trace::RecorderUser", "Object"]
      end

      it "keeps a call's place in the tree when a call inside it is not recorded" do
        outer = register(:outer)
        elsewhere = register(:elsewhere, file: "vendor/x.rb")
        inner = register(:inner)
        recorder.record(outer, receiver) do
          recorder.record(elsewhere, receiver) { nil }
          recorder.record(inner, receiver) { nil }
        end

        expect(logger.calls.map { |call| call[:stack_uuid] }.uniq.size).to eq 1
        expect(logger.calls.last[:path].parent.frame[1]).to eq :outer
      end

      it "gives a top-level call a path with no caller" do
        id = register(:foo)
        recorder.record(id, receiver) { nil }

        expect(logger.calls.first[:path].parent).to be_nil
      end

      it "unwinds the call tree even when the block raises" do
        raising = register(:boom)
        expect { recorder.record(raising, receiver) { raise "boom" } }.to raise_error("boom")

        after = register(:after)
        recorder.record(after, receiver) { nil }
        expect(logger.calls.last[:step]).to eq 1
      end

      it "caches the include decision per file" do
        id = register(:foo)
        expect(inclusion).to receive(:include?).once.and_call_original

        recorder.record(id, receiver) { nil }
        recorder.record(id, receiver) { nil }
      end

      context "with a gem included three calls deep" do
        let(:inclusion) { Inclusion.new(included: ["app", __dir__], gems: { "/gems/shout" => 3 }) }
        let(:app) { register(:app) }
        let(:shout) { register_gem(:shout) }
        let(:louder) { register_gem(:louder) }

        def register_gem(name)
          register(name, file: "/gems/shout/lib/shout.rb").tap { |id| registry.limit(id, 3) }
        end

        def recorded = logger.calls.map { |call| call[:called_name] }

        it "does not record a call deeper into the gem that was not made from a line of an included gem" do
          recorder.record(app, receiver) do
            recorder.record(shout, receiver) { recorder.record(louder, receiver) { nil } }
          end

          expect(recorded).to eq %i[app shout]
        end

        it "leaves the tree where it was after a call it did not record" do
          recorder.record(app, receiver) do
            recorder.record(shout, receiver) do
              recorder.record(louder, receiver) { nil }
              recorder.record(register(:back_in_the_app), receiver) { nil }
            end
          end

          expect(logger.calls.last[:path].parent.frame[1]).to eq :shout
        end

        it "caches which gem a file belongs to" do
          expect(inclusion).to receive(:gem_depth).once.and_call_original

          recorder.record(app, receiver) do
            recorder.record(shout, receiver) { 2.times { recorder.record(louder, receiver) { nil } } }
          end
        end
      end

      context "for a class that answers through method_missing" do
        let(:id) { register(:method_missing) }

        it "records the name that was asked for beside the call" do
          recorder.record(id, receiver, [:payload_id, 1]) { nil }

          call = logger.calls.first
          expect(logger.answered).to eq [{ stack_uuid: call[:stack_uuid], step: call[:step], name: :payload_id }]
        end

        it "records no name when it was called by hand with none, or with something that is no name" do
          [nil, [], ["payload_id"]].each { |args| recorder.record(id, receiver, args) { nil } }

          expect(logger.answered).to be_empty
        end

        it "records no name for any other method that is handed a Symbol first" do
          recorder.record(register(:echo), receiver, [:payload_id]) { nil }

          expect(logger.answered).to be_empty
        end
      end

      context "with a hold" do
        subject(:recorder) do
          described_class.new(registry: registry, inclusion: inclusion, logger: logger,
                              capture: Capture.new(tier: 1, hold: hold))
        end

        let(:hold) { FakeHold.new }

        it "tells it of a tree once as it begins and once as it ends, however many calls are in it" do
          outer = register(:outer)
          inner = register(:inner)
          recorder.record(outer, receiver) { 2.times { recorder.record(inner, receiver) { nil } } }

          expect([hold.began, hold.ended]).to eq [[State.current], [[State.current, nil]]]
        end
      end

      context "when a call under another cannot be recorded" do
        subject(:recorder) do
          described_class.new(registry: registry, inclusion: inclusion, logger: logger,
                              capture: Capture.new(tier: 1, hold: hold))
        end

        let(:hold) { FakeHold.new }
        let(:logger) do
          Class.new(FakeLogger) do
            def log_call(path:, **) = path.frame[1] == :unwritable ? raise(NoMethodError, "a bug") : super
          end.new
        end
        let(:outer) { register(:outer) }
        let(:sibling) { register(:sibling) }

        around do |example|
          Failsafe.strict = false
          stderr = $stderr
          $stderr = StringIO.new
          example.run
        ensure
          $stderr = stderr
          Failsafe.strict = true
          Failsafe.reset
        end

        def caller_of_the_next_call_after(id)
          recorder.record(outer, receiver) do
            expect(recorder.record(id, receiver) { :ran }).to eq :ran
            recorder.record(sibling, receiver) { nil }
          end
          logger.calls.last[:path].parent.frame[1]
        end

        it "leaves the caller on the tree when the call is not in the registry" do
          expect(caller_of_the_next_call_after(registry.size + 1)).to eq :outer
          expect(Failsafe.errors).to eq 1
        end

        it "takes the call back off the tree when its row cannot be written" do
          expect(caller_of_the_next_call_after(register(:unwritable))).to eq :outer
          expect(Failsafe.errors).to eq 1
        end

        context "when the tree itself fails under it" do
          subject(:recorder) do
            described_class.new(registry: registry, inclusion: inclusion, logger: logger,
                                capture: Capture.new(tier: 3, hold: hold))
          end

          let!(:state) { State.current }

          after { state.leave until state.depth.zero? }

          def failing_once(target, name)
            failed = false
            allow(target).to receive(name).and_wrap_original do |original, *args|
              next original.call(*args) if failed

              failed = true
              raise NoMethodError, "a bug"
            end
          end

          def after_a_call_that(id = register(:inner), &block)
            recorder.record(outer, receiver) do
              yield_self { block ? instance_exec(id, &block) : recorder.record(id, receiver) { :ran } }
              recorder.record(sibling, receiver) { nil }
            end
            recorder.record(outer, receiver) { nil }
            calls = logger.calls.last(2)
            [calls.first[:path].parent.frame[1], calls.last[:step], state.depth]
          end

          it "puts the tree right when the state fails to take a call off as it returns" do
            failing_once(state, :leave)

            expect(after_a_call_that).to eq [:outer, 1, 0]
          end

          it "puts the tree right when the state fails to take off a call a throw left" do
            failing_once(state, :leave)
            left = after_a_call_that { |id| catch(:halt) { recorder.record(id, receiver) { throw :halt } } }

            expect(left).to eq [:outer, 1, 0]
          end

          it "puts the tree right when the state fails to take back a call whose row could not be written" do
            failing_once(state, :leave)

            expect(after_a_call_that(register(:unwritable))).to eq [:outer, 1, 0]
          end

          it "puts the tree right when the fiber's state cannot be had again while a call returns" do
            left = after_a_call_that do |id|
              recorder.record(id, receiver) do
                asked = 0
                allow(State).to receive(:current) { (asked += 1) == 1 ? state : raise(NoMethodError, "a bug") }
              end
              allow(State).to receive(:current).and_call_original
            end

            expect(left).to eq [:outer, 1, 0]
          end

          it "makes the call unrecorded, and counts one fault, when the fiber's state cannot be had" do
            allow(State).to receive(:current).and_raise(NoMethodError, "a bug")
            ran = recorder.record(outer, receiver) { :ran }
            allow(State).to receive(:current).and_call_original

            expect([ran, Failsafe.errors, logger.calls]).to eq [:ran, 1, []]
          end

          it "starts the next tree afresh when the state fails to take the root off" do
            recorder.record(outer, receiver) { failing_once(state, :leave) }
            recorder.record(outer, receiver) { nil }

            expect([logger.calls.last[:step], state.depth]).to eq [1, 0]
          end

          it "starts the next tree afresh when the hold fails as a tree begins" do
            failing_once(hold, :tree_began)

            expect(Array.new(2) { recorder.record(outer, receiver) { :ran } }).to eq %i[ran ran]
            expect([logger.calls.map { |call| call[:step] }, state.depth]).to eq [[1], 0]
          end

          context "with a hold that fails as a tree ends" do
            let(:hold) { FailingHold.new }

            it "tells the hold once of a call that ends with none in flight" do
              recorder.finish(:token, nil, nil)
              recorder.exit_tree

              expect([hold.ended.size, state.depth]).to eq [2, 0]
            end
          end
        end

        context "at tier 3, when no return can be written" do
          subject(:recorder) do
            described_class.new(registry: registry, inclusion: inclusion, logger: logger, capture: Capture.new(tier: 3))
          end

          before { allow(logger).to receive(:log_return).and_raise(NoMethodError, "a bug") }

          it "still takes each call off the tree as it returns" do
            expect(caller_of_the_next_call_after(register(:inner))).to eq :outer
            expect(Failsafe.errors).to eq 3
          end
        end

        context "when the hold fails as a tree ends" do
          let(:hold) { FailingHold.new }

          it "returns what the root returned, and starts the next tree afresh" do
            expect(Array.new(2) { recorder.record(outer, receiver) { :ran } }).to eq %i[ran ran]
            expect(logger.calls.map { |call| call[:step] }).to eq [1, 1]
            expect([hold.ended.size, Failsafe.errors]).to eq [2, 2]
          end

          it "lets a throw through the root go where it was thrown to" do
            thrown = catch(:halt) { recorder.record(outer, receiver) { throw :halt, :thrown } }

            expect([thrown, hold.ended.size, Failsafe.errors]).to eq [:thrown, 1, 1]
          end

          it "runs a root whose row cannot be written, with the tree ended once" do
            expect(recorder.record(register(:unwritable), receiver) { :ran }).to eq :ran
            expect([hold.ended.size, Failsafe.errors]).to eq [1, 2]
          end
        end

        it "starts the next tree afresh, and tells the hold the tree ended, when the root's row cannot be written" do
          recorder.record(register(:unwritable), receiver) { nil }
          recorder.record(outer, receiver) { nil }

          expect(logger.calls.map { |call| call[:step] }).to eq [1]
          expect(hold.ended.size).to eq 2
        end
      end

      it "records a call with no call site when it is told to look further up than the stack goes" do
        token = recorder.before(register(:foo), receiver, nil, nil, 100_000)
        recorder.finish(token, nil, nil)

        expect(logger.calls.first).to include(called_name: :foo, call_file: nil, call_line: nil)
      end

      it "captures no arg classes at tier 1, even when args are present" do
        id = register(:foo)
        recorder.record(id, receiver, ["hi"]) { nil }
        expect(logger.calls.first[:arg_classes]).to be_nil
      end

      it "emits no kwargs row at tier 1, even when keyword args are present" do
        id = register(:foo)
        recorder.record(id, receiver, [], { limit: 10 }) { nil }
        expect(logger.kwargs).to be_empty
      end

      it "counts a tree nothing named an entry point for, and stamps none on it" do
        recorder.record(register(:foo), receiver) { nil }

        expect([recorder.seen.to_h.fetch("trees"), logger.entries])
          .to eq [{ "spec" => 0, "run" => 0, "unknown" => 1 }, []]
      end

      it "tells the tally its capture names of each tree" do
        seen = spy("seen")
        capture = Capture.new(tier: 1, seen: seen)
        recorder = described_class.new(registry: registry, inclusion: inclusion, logger: logger, capture: capture)
        State.current.entry_point = "GET /foo"
        recorder.record(register(:foo), receiver) { nil }

        expect(seen).to have_received(:tree).with("GET /foo").once
      end

      context "entry-point identity" do
        before { State.current.entry_point = "spec/foo_spec.rb:42" }

        it "stamps the entry point on the tree root, keyed by the tree uuid (even at tier 1)" do
          id = register(:foo)
          recorder.record(id, receiver) { nil }

          call = logger.calls.first
          expect(logger.entries).to eq [{ stack_uuid: call[:stack_uuid], entry_point: "spec/foo_spec.rb:42" }]
        end

        it "counts each tree it starts once, by its entry point" do
          outer = register(:outer)
          inner = register(:inner)
          2.times { recorder.record(outer, receiver) { recorder.record(inner, receiver) { nil } } }

          expect(recorder.seen.to_h).to include("trees" => { "spec" => 2, "run" => 0, "unknown" => 0 },
                                                "entry_points" => 1)
        end

        it "stamps once per tree, not once per call" do
          outer = register(:outer)
          inner = register(:inner)
          recorder.record(outer, receiver) { recorder.record(inner, receiver) { nil } }

          expect(logger.entries.size).to eq 1
        end

        it "stamps each fresh tree with the same standing identity" do
          id = register(:foo)
          recorder.record(id, receiver) { nil }
          recorder.record(id, receiver) { nil }

          expect(logger.entries.map { |e| e[:entry_point] }).to eq ["spec/foo_spec.rb:42"] * 2
          expect(logger.entries.map { |e| e[:stack_uuid] }.uniq.size).to eq 2
        end
      end

      it "does not stamp an entry point when none is set" do
        id = register(:foo)
        recorder.record(id, receiver) { nil }
        expect(logger.entries).to be_empty
      end

      context "with a request or job running inside the entry point" do
        before do
          State.current.entry_point = "spec/requests/books_spec.rb:4"
          State.current.inner_entry = "GET /books (BooksController#index)"
        end

        after { State.current.inner_entry = nil }

        it "stamps it on every tree that opens, beside the entry point" do
          id = register(:foo)
          recorder.record(id, receiver) { nil }
          recorder.record(id, receiver) { nil }

          expect(logger.inner_entries).to eq(logger.entries.map do |entry|
            { stack_uuid: entry[:stack_uuid], identity: "GET /books (BooksController#index)" }
          end)
          expect(logger.entries.size).to eq 2
        end

        it "stamps it on the tree in flight when asked to, since that tree opened before the request began" do
          id = register(:foo)
          State.current.inner_entry = nil
          recorder.record(id, receiver) do
            State.current.inner_entry = "GET /books (BooksController#index)"
            recorder.stamp_inner_entry
          end

          expect(logger.inner_entries)
            .to eq [{ stack_uuid: logger.calls.first[:stack_uuid], identity: "GET /books (BooksController#index)" }]
        end

        it "stamps the tree in flight from inside its own capture, so the write is not recorded as a call" do
          capturing = nil
          allow(logger).to receive(:log_inner_entry) { capturing = State.current.capturing? }
          recorder.record(register(:foo), receiver) { recorder.stamp_inner_entry }

          expect(capturing).to be true
        end

        it "stamps nothing when asked with no tree in flight: the next tree to open takes it" do
          recorder.stamp_inner_entry

          expect(logger.inner_entries).to be_empty
        end
      end

      it "stamps no inner entry on a tree when none is set" do
        State.current.entry_point = "spec/foo_spec.rb:42"
        recorder.record(register(:foo), receiver) { nil }

        expect(logger.inner_entries).to be_empty
      end

      context "at tier 2" do
        subject(:recorder) do
          described_class.new(registry: registry, inclusion: inclusion, logger: logger, capture: Capture.new(tier: 2))
        end

        it "captures the class of each positional argument" do
          id = register(:foo)
          recorder.record(id, receiver, ["hi", 42, :sym]) { nil }
          expect(logger.calls.first[:arg_classes]).to eq %w[String Integer Symbol]
        end

        it "tells a class passed as an argument from an instance of it" do
          id = register(:foo)
          recorder.record(id, receiver, [String, "hi"], { on: Comparable }) { nil }

          expect(logger.calls.first[:arg_classes]).to eq ["#<Class:String>", "String"]
          expect(logger.kwargs.first[:kwarg_classes]).to eq(on: "#<Class:Comparable>")
        end

        it "captures an empty list when the call had no args" do
          id = register(:foo)
          recorder.record(id, receiver, []) { nil }
          expect(logger.calls.first[:arg_classes]).to eq []
        end

        it "captures no object ids below tier 3" do
          id = register(:foo)
          recorder.record(id, receiver, ["hi"]) { nil }
          expect(logger.calls.first).to include(receiver_id: nil, arg_ids: nil)
        end

        it "captures each keyword argument's class, keyed by name, with no ids below tier 3" do
          id = register(:foo)
          recorder.record(id, receiver, [], { limit: 10, name: "x" }) { nil }

          kw = logger.kwargs.first
          expect(kw[:kwarg_classes]).to eq(limit: "Integer", name: "String")
          expect(kw[:kwarg_ids]).to be_nil
        end

        it "correlates the kwargs row with its call by uuid and step" do
          id = register(:foo)
          recorder.record(id, receiver, [], { limit: 10 }) { nil }

          call = logger.calls.first
          expect(logger.kwargs.first).to include(stack_uuid: call[:stack_uuid], step: call[:step])
        end

        it "emits no kwargs row when the call had no keyword arguments" do
          id = register(:foo)
          recorder.record(id, receiver, [1, 2], {}) { nil }
          expect(logger.kwargs).to be_empty
        end
      end

      context "at tier 3" do
        subject(:recorder) do
          described_class.new(registry: registry, inclusion: inclusion, logger: logger, capture: Capture.new(tier: 3))
        end

        it "captures the receiver's object id for the duck-type join" do
          id = register(:foo)
          recorder.record(id, receiver) { nil }
          expect(logger.calls.first[:receiver_id]).to eq receiver.object_id
        end

        it "captures each positional argument's object id, paired with its class, and 0 for a number's" do
          id = register(:foo)
          args = ["hi", 42, 1.5, :sym]
          recorder.record(id, receiver, args) { nil }

          call = logger.calls.first
          expect(call[:arg_classes]).to eq %w[String Integer Float Symbol]
          expect(call[:arg_ids]).to eq [args.first.object_id, 0, 0, 0]
        end

        it "still records the receiver id when the call had no args" do
          id = register(:foo)
          recorder.record(id, receiver, []) { nil }

          call = logger.calls.first
          expect(call[:receiver_id]).to eq receiver.object_id
          expect(call[:arg_ids]).to eq []
        end

        it "captures each keyword argument's class and object id, keyed by name" do
          id = register(:foo)
          kwargs = { limit: 10, name: "x" }
          recorder.record(id, receiver, [], kwargs) { nil }

          kw = logger.kwargs.first
          expect(kw[:kwarg_classes]).to eq(limit: "Integer", name: "String")
          expect(kw[:kwarg_ids]).to eq(limit: 0, name: kwargs[:name].object_id)
        end

        it "records the return value's class and object id" do
          id = register(:foo)
          result = "returned"
          recorder.record(id, receiver) { result }

          ret = logger.returns.first
          expect(ret).to include(return_class: "String", return_id: result.object_id)
        end

        it "captures an Array return's elements (class and id) with its true size, capped at 16" do
          id = register(:foo)
          first = "a"
          recorder.record(id, receiver) { [first, 2] }
          expect(logger.returns.first).to include(return_class: "Array",
                                                  elements: [2,
                                                             [["String", first.object_id], ["Integer", 0]]])

          recorder.record(id, receiver) { Array.new(20, :x) }
          expect(logger.returns.last[:elements][0]).to eq 20
          expect(logger.returns.last[:elements][1].size).to eq 16
        end

        it "tells a returned class from an instance of it, alone or in an Array" do
          id = register(:foo)
          recorder.record(id, receiver) { String }
          recorder.record(id, receiver) { [String] }

          expect(logger.returns.first).to include(return_class: "#<Class:String>")
          expect(logger.returns.last[:elements]).to eq [1, [["#<Class:String>", String.object_id]]]
        end

        it "captures no elements for a non-Array return" do
          id = register(:foo)
          recorder.record(id, receiver) { { a: 1 } }
          expect(logger.returns.first).to include(elements: nil)
        end

        it "records no return for a call a throw left" do
          id = register(:foo)
          catch(:halt) { recorder.record(id, receiver) { throw :halt } }

          expect(logger.returns).to be_empty
        end

        it "correlates the return row with its call by uuid and step" do
          id = register(:foo)
          recorder.record(id, receiver) { :ok }

          call = logger.calls.first
          ret = logger.returns.first
          expect(ret).to include(stack_uuid: call[:stack_uuid], step: call[:step])
        end

        it "records no return row when the block raises" do
          id = register(:boom)
          expect { recorder.record(id, receiver) { raise "boom" } }.to raise_error("boom")

          expect(logger.calls.size).to eq 1
          expect(logger.returns).to be_empty
        end

        it "records no unwind row below tier 4, even when the block raises" do
          id = register(:boom)
          expect { recorder.record(id, receiver) { raise "boom" } }.to raise_error("boom")
          expect(logger.unwinds).to be_empty
        end
      end

      context "at tier 4" do
        subject(:recorder) do
          described_class.new(registry: registry, inclusion: inclusion, logger: logger, capture: Capture.new(tier: 4))
        end

        it "records the exception class on unwind and re-raises the original error" do
          id = register(:boom)
          expect { recorder.record(id, receiver) { raise ArgumentError, "bad" } }
            .to raise_error(ArgumentError, "bad")

          expect(logger.unwinds.first).to include(exception_class: "ArgumentError")
        end

        it "records where it was raised and, for a missing method, what was called on what" do
          id = register(:boom)
          expect { recorder.record(id, receiver) { nil.upcase } }.to raise_error(NoMethodError)

          expect(logger.unwinds.first).to include(raised_at: [__FILE__, __LINE__ - 2], missing: %w[upcase NilClass])
        end

        it "records the exception at any tier above this one too" do
          higher = described_class.new(registry: registry, inclusion: inclusion, logger: logger,
                                       capture: Capture.new(tier: 5))

          expect { higher.record(register(:foo), receiver) { raise ArgumentError } }.to raise_error(ArgumentError)
          expect(logger.unwinds.map { |row| row[:exception_class] }).to eq ["ArgumentError"]
        end

        it "correlates the unwind row with its call by uuid and step" do
          id = register(:boom)
          expect { recorder.record(id, receiver) { raise "boom" } }.to raise_error("boom")

          call = logger.calls.first
          expect(logger.unwinds.first).to include(stack_uuid: call[:stack_uuid], step: call[:step])
        end

        it "emits an unwind but no return row when the block raises" do
          id = register(:boom)
          expect { recorder.record(id, receiver) { raise "boom" } }.to raise_error("boom")

          expect(logger.returns).to be_empty
          expect(logger.unwinds.size).to eq 1
        end

        it "still captures the ids tier 3 does, of the receiver, the arguments and the keywords" do
          id = register(:foo)
          arg = +"arg"
          word = +"word"
          recorder.record(id, receiver, [arg], { key: word }) { nil }

          expect(logger.calls.first).to include(receiver_id: receiver.object_id, arg_ids: [arg.object_id])
          expect(logger.kwargs.first).to include(kwarg_ids: { key: word.object_id })
        end

        it "takes a call made while an exception is handled, and that returns, for one that returned" do
          id = register(:foo)
          begin
            raise "handled around the call"
          rescue RuntimeError
            recorder.record(id, receiver) { :ok }
          end

          expect([logger.returns.size, logger.unwinds]).to eq [1, []]
        end

        it "takes a call made while an exception is handled, and that a throw left, for one that only left" do
          id = register(:foo)
          begin
            raise "handled around the call"
          rescue RuntimeError
            catch(:halt) { recorder.record(id, receiver) { throw :halt } }
          end

          expect([logger.returns, logger.unwinds]).to eq [[], []]
        end

        it "emits a return but no unwind row on a normal return" do
          id = register(:foo)
          recorder.record(id, receiver) { :ok }

          expect(logger.unwinds).to be_empty
          expect(logger.returns.size).to eq 1
        end
      end

      it "records no return row below tier 3" do
        recorder = described_class.new(registry: registry, inclusion: inclusion, logger: logger,
                                       capture: Capture.new(tier: 2))
        id = register(:foo)
        recorder.record(id, receiver) { :ok }
        expect(logger.returns).to be_empty
      end

      context "with a novelty gate" do
        let(:novelty) { instance_double(Novelty) }

        subject(:recorder) do
          described_class.new(registry: registry, inclusion: inclusion, logger: logger,
                              capture: Capture.new(tier: 1, novelty: novelty))
        end

        it "records only the calls the gate approves" do
          id = register(:foo)
          allow(novelty).to receive(:record?).and_return(true, false)

          recorder.record(id, receiver) { nil }
          recorder.record(id, receiver) { nil }
          expect(logger.calls.size).to eq 1
        end

        it "still enters and leaves the tree for a skipped call" do
          id = register(:foo)
          allow(novelty).to receive(:record?).and_return(false, true)

          recorder.record(id, receiver) { nil }
          recorder.record(id, receiver) { nil }
          expect(logger.calls.last[:step]).to eq 1
        end

        it "emits no return row for a call the gate skipped" do
          recorder = described_class.new(
            registry: registry, inclusion: inclusion, logger: logger, capture: Capture.new(novelty: novelty, tier: 3)
          )
          id = register(:foo)
          allow(novelty).to receive(:record?).and_return(false)

          recorder.record(id, receiver) { :ok }
          expect(logger.returns).to be_empty
        end

        context "when a kept call's ancestors were skipped" do
          subject(:recorder) do
            described_class.new(registry: registry, inclusion: inclusion, logger: logger,
                                capture: Capture.new(tier: 1, novelty: Novelty.new))
          end

          let(:ids) { %i[a b y z].to_h { |name| [name, register(name, line: name.to_s.ord)] } }

          def run(*route)
            name, *rest = route
            recorder.record(ids.fetch(name), receiver) { rest.empty? ? nil : run(*rest) }
          end

          def lineage(path)
            path.parent ? [*lineage(path.parent), path.parent.frame[1]] : []
          end

          before { 2.times { run(:a, :b, :z) } }

          it "writes the call alone, with a path that names every ancestor from the root" do
            run(:a, :b, :y)

            kept = logger.calls.select { |call| call[:stack_uuid] == logger.calls.last[:stack_uuid] }
            expect(kept.map { |call| [call[:called_name], call[:step]] }).to eq [[:y, 3]]
            expect(lineage(kept.last[:path])).to eq %i[a b]
          end

          it "gives a route the path it had the first time it was recorded" do
            first_z = logger.calls.find { |call| call[:called_name] == :z }[:path]
            64.times { run(:a, :b, :z) }

            expect(logger.calls.last[:path]).to eq first_z
          end
        end

        it "writes no entry row for a tree in which the gate skipped every call" do
          State.current.entry_point = "spec/foo_spec.rb:42"
          id = register(:foo)
          allow(novelty).to receive(:record?).and_return(false)

          recorder.record(id, receiver) { nil }
          expect(logger.entries).to be_empty
        end

        it "stamps the entry point when the first call the gate keeps sits below a skipped root" do
          State.current.entry_point = "spec/foo_spec.rb:42"
          outer = register(:outer)
          inner = register(:inner)
          allow(novelty).to receive(:record?).and_return(false, true)

          recorder.record(outer, receiver) { recorder.record(inner, receiver) { nil } }

          kept = logger.calls.last
          expect(logger.entries).to eq [{ stack_uuid: kept[:stack_uuid], entry_point: "spec/foo_spec.rb:42" }]
        end
      end
    end
  end
end
