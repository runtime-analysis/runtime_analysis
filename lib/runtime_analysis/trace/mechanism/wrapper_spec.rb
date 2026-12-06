# frozen_string_literal: true

require "runtime_analysis/trace/mechanism/wrapper"
require "runtime_analysis/trace/mechanism/ruby_wrapper"

module RuntimeAnalysis
  module Trace
    module Mechanism
      RSpec.describe Wrapper, :extension do
        subject(:wrapper) { described_class.new }

        let(:records) { [] }
        let(:captured_args) { [] }
        let(:captured_kwargs) { [] }

        before do
          Native.wrapper.start(1)

          capture = lambda do |id, receiver, args, kwargs|
            records << [id, receiver]
            captured_args << args
            captured_kwargs << kwargs
            nil
          end
          allow(Trace).to receive(:record_before_native, &capture)
          allow(Trace).to receive(:record_finish)

          allow(Trace).to receive(:record) do |id, receiver, args = nil, kwargs = nil, &body|
            capture.call(id, receiver, args, kwargs)
            body.call
          end
        end

        after do
          Native.wrapper.stop
        end

        it "wraps a method unprobed unless told otherwise" do
          allow(Native.wrapper).to receive(:leave).and_call_original
          allow(Trace).to receive(:record_before_native).and_return(:token)
          target = Class.new { def half(number) = number / 2 }
          RubyWrapper.new(tier: 1).wrap(target, :half, id: 1)

          expect(target.new.half(4)).to eq 2
          expect(Native.wrapper).to have_received(:leave).with(:token)
        end

        it "hands the probe on to the method it defines" do
          allow(Native.wrapper).to receive(:leave).and_call_original
          allow(Trace).to receive(:record_before_native).and_return(:token)
          target = Class.new { def half(number) = number / 2 }
          RubyWrapper.new(tier: 1).wrap(target, :half, id: 1, probed: true)

          expect(target.new.half(4)).to eq 2
          expect(Native.wrapper).to have_received(:leave).with(:token, 2, nil, true)
        end

        it "wraps an instance method, forwarding args/kwargs/block and returning its value" do
          target = Class.new do
            def greet(name, excited:, &block)
              "#{block.call}#{name}#{excited ? "!" : ""}"
            end
          end
          wrapper.wrap(target, :greet, id: 7)

          obj = target.new
          result = obj.greet("Sam", excited: true) { "hi " }
          expect(result).to eq "hi Sam!"
          expect(records).to eq [[7, obj]]
        end

        it "passes the positional arguments to record for tier-2 capture" do
          Native.wrapper.start(2)
          target = Class.new { def add(first, second) = first + second }
          wrapper.wrap(target, :add, id: 1)

          target.new.add(2, 3)
          expect(captured_args.first).to eq [2, 3]
        end

        it "passes the keyword arguments to record for kwargs capture" do
          Native.wrapper.start(2)
          target = Class.new { def page(limit:, offset:) = limit + offset }
          wrapper.wrap(target, :page, id: 1)

          target.new.page(limit: 10, offset: 5)
          expect(captured_kwargs.first).to eq(limit: 10, offset: 5)
        end

        it "wraps a class method, passing the class as receiver" do
          target = Class.new do
            def self.build(factor) = factor * 2
          end
          wrapper.wrap(target.singleton_class, :build, id: 3)

          expect(target.build(5)).to eq 10
          expect(records).to eq [[3, target]]
        end

        it "wraps an operator method via the dynamic form" do
          target = Class.new do
            def +(other) = other + 1
          end
          wrapper.wrap(target, :+, id: 1)

          expect(target.new + 10).to eq 11
          expect(records).to match([[1, an_instance_of(target)]])
        end

        it "preserves private visibility" do
          target = Class.new do
            private

            def secret = 42
          end
          wrapper.wrap(target, :secret, id: 1)

          obj = target.new
          expect { obj.secret }.to raise_error(NoMethodError)
          expect(obj.send(:secret)).to eq 42
        end

        it "recognizes its own prepend modules and nothing else" do
          target = Class.new { def foo = 1 }
          wrapper.wrap(target, :foo, id: 1)

          expect(target.ancestors.any? { |m| wrapper.own?(m) }).to be true
          expect(wrapper.own?(Module.new)).to be false
        end

        it "resyncs a wrapped method to the target's own visibility" do
          target = Class.new { def foo = 1 }
          wrapper.wrap(target, :foo, id: 1)
          target.send(:private, :foo)
          wrapper.resync_visibility(target)

          obj = target.new
          expect { obj.foo }.to raise_error(NoMethodError)
          expect(obj.send(:foo)).to eq 1
        end

        it "knows which targets it has wrapped something of" do
          target = Class.new { def foo = 1 }

          expect { wrapper.wrap(target, :foo, id: 1) }.to change { wrapper.wrapped?(target) }.from(false).to(true)
        end

        shared_examples "a wrapper dropped while a handle on it is held" do
          let(:target) do
            Class.new { def greet(name, loud: false, &block) = "hi #{name}#{"!" if loud}#{block&.call}" }
          end
          let(:person) { target.new }

          def dropped_with_handle
            original = target.instance_method(:greet)
            wrapper.wrap(target, :greet, id: 7)
            handle = Kernel.instance_method(:method).bind_call(person, :greet)
            wrapper.unwrap(target, :greet, beneath: original)
            target.define_method(:greet) { |*, **| :replacement }
            handle
          end

          it "runs the definition it was dropped from, not what replaced it, and records the call" do
            handle = dropped_with_handle

            expect(handle.call("Sam", loud: true) { "?" }).to eq "hi Sam!?"
            expect(records).to eq [[7, person]]
          end

          it "calls what lies beneath again once the name is wrapped again" do
            dropped_with_handle
            wrapper.wrap(target, :greet, id: 8)

            expect(person.greet("Sam")).to eq :replacement
            expect(records).to eq [[8, person]]
          end
        end

        it_behaves_like "a wrapper dropped while a handle on it is held"

        it "reuses one prepend module per target" do
          target = Class.new do
            def a = 1
            def b = 2
          end
          wrapper.wrap(target, :a, id: 1)
          wrapper.wrap(target, :b, id: 2)

          expect(target.ancestors.count { |m| wrapper.own?(m) }).to eq 1
        end
      end
    end
  end
end
