# frozen_string_literal: true

require "runtime_analysis/trace/mechanism/pure_wrapper"
require "tmpdir"

module RuntimeAnalysis
  module Trace
    module Mechanism
      RSpec.describe PureWrapper do
        subject(:wrapper) { described_class.new(tier: tier) }

        let(:tier) { 1 }
        let(:records) { [] }

        before do
          capture = lambda do |id, receiver, args = nil, kwargs = nil, &body|
            records << [id, receiver, args, kwargs]
            body.call
          end
          allow(Trace).to receive(:record, &capture)
          allow(Trace).to receive(:record_spread) do |id, receiver, *args, **kwargs, &body|
            capture.call(id, receiver, args, kwargs, &body)
          end
        end

        it "hands on the name a method_missing was asked for, at tier 1 too" do
          target = Class.new do
            def method_missing(name, *) = name
            def respond_to_missing?(*) = true
          end
          wrapper.wrap(target, :method_missing, id: 3)
          obj = target.new

          expect([obj.anything, records]).to eq [:anything, [[3, obj, [:anything], {}]]]
        end

        it "needs no extension" do
          expect(wrapper.needs_extension?).to be false
        end

        it "wraps an instance method, forwarding args/kwargs/block and returning its value" do
          target = Class.new do
            def greet(name, excited:, &block)
              "#{block.call}#{name}#{excited ? "!" : ""}"
            end
          end
          wrapper.wrap(target, :greet, id: 7)

          obj = target.new
          expect(obj.greet("Sam", excited: true) { "hi " }).to eq "hi Sam!"
          expect(records).to eq [[7, obj, [], {}]]
        end

        describe "the method it writes, for a class whose namespace has its own Trace, Native, ENTRY and DISPLACED" do
          let(:impostor) do
            Class.new(BasicObject) do
              def method_missing(name, *) = ::Kernel.raise(::NoMethodError, "the host's own #{name}")
              def respond_to_missing?(*) = true
            end.new
          end

          def hosted
            space = Module.new
            target = space.module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
              class Target
                def greet(name) = "hi \#{name}"
                def fail(message) = raise(ArgumentError, message)
                define_method(:"greet loudly") { |name| "HI \#{name}" }
                self
              end
            RUBY
            names = %i[Trace Native ENTRY DISPLACED]
            [space, target].product(names).each { |scope, name| scope.const_set(name, impostor) }
            target
          end

          it "calls the recorder's own, by a name and by a block" do
            target = hosted
            wrapper.wrap(target, :greet, id: 1)
            wrapper.wrap(target, :"greet loudly", id: 2)
            obj = target.new

            expect([obj.greet("Sam"), obj.public_send(:"greet loudly", "Sam")]).to eq ["hi Sam", "HI Sam"]
            expect(records.map(&:first)).to eq [1, 2]
          end
        end

        context "at tier 2" do
          let(:tier) { 2 }

          it "hands the arguments to the recorder" do
            target = Class.new { def place(item, count, at:) = [item, count, at] }
            wrapper.wrap(target, :place, id: 1)

            obj = target.new
            expect(obj.place("tea", 2, at: 3)).to eq ["tea", 2, 3]
            expect(records).to eq [[1, obj, ["tea", 2], { at: 3 }]]
          end

          it "hands a splat's arguments to the recorder for a method with an optional parameter" do
            target = Class.new { def place(item, count = 1) = [item, count] }
            wrapper.wrap(target, :place, id: 1)

            obj = target.new
            expect(obj.place("tea")).to eq ["tea", 1]
            expect(records).to eq [[1, obj, ["tea"], {}]]
          end
        end

        it "wraps a name def cannot take" do
          unspeakable = "with space"
          target = Class.new { define_method(unspeakable) { |times| "x" * times } }
          wrapper.wrap(target, :"with space", id: 1)

          expect(target.new.public_send("with space", 2)).to eq "xx"
          expect(records.map(&:first)).to eq [1]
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

        it "stands in front of a method that reads its caller's frame, which then meets the wrapper" do
          Dir.mktmpdir do |dir|
            path = File.join(dir, "locator.rb")
            File.write(path, "class PureLocator\n  def self.called_from = caller_locations(1, 1).first.path\nend\n")
            load path
            wrapper.wrap(PureLocator.singleton_class, :called_from, id: 1)

            expect(PureLocator.called_from).to eq "(runtime_analysis wrapper)"
          ensure
            Object.send(:remove_const, :PureLocator) if Object.const_defined?(:PureLocator)
          end
        end

        it "runs the definition a dropped wrapper was dropped from when called through a handle" do
          target = Class.new { def greet(name) = "hi #{name}" }
          person = target.new
          original = target.instance_method(:greet)
          wrapper.wrap(target, :greet, id: 7)
          handle = Kernel.instance_method(:method).bind_call(person, :greet)
          wrapper.unwrap(target, :greet, beneath: original)
          target.define_method(:greet) { |*| :replacement }
          allow(Trace).to receive(:call_displaced).and_call_original

          expect(handle.call("Sam")).to eq "hi Sam"
          expect(records.map(&:first)).to eq [7]
        end
      end
    end
  end
end
