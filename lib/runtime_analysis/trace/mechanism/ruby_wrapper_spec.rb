# frozen_string_literal: true

require "runtime_analysis/trace/mechanism/ruby_wrapper"
require "tmpdir"

module RuntimeAnalysis
  module Trace
    module Mechanism
      class RubyWrapper
        RSpec.describe RubyWrapper, :extension do
          subject(:wrapper) { described_class.new(tier: tier) }

          let(:tier) { 1 }
          let(:records) { [] }
          let(:captured_args) { [] }
          let(:captured_kwargs) { [] }

          before do
            Native.wrapper.start(tier)

            capture = lambda do |id, receiver, args, kwargs, _depth = nil|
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
              expect(records).to eq [[1, obj], [2, obj]]
            end

            context "at tier 3" do
              let(:tier) { 3 }

              it "tells the recorder's own Trace of an error, and raises the program's" do
                allow(Trace).to receive(:raised_in)
                target = hosted
                wrapper.wrap(target, :fail, id: 1)
                obj = target.new

                expect { obj.fail("the program's own") }.to raise_error(ArgumentError, "the program's own")
                expect(Trace).to have_received(:raised_in).with(obj, an_instance_of(ArgumentError))
              end
            end
          end

          it "passes a block through to a method with only required parameters" do
            target = Class.new { def each_twice(item) = [yield(item), yield(item)] }
            wrapper.wrap(target, :each_twice, id: 1)

            expect(target.new.each_twice(2) { |n| n * 3 }).to eq [6, 6]
          end

          it "forwards to a method whose parameter has no name, as an attr_writer's has not" do
            target = Class.new do
              attr_writer :name
              attr_reader :name
            end
            wrapper.wrap(target, :name=, id: 1)

            obj = target.new
            obj.name = "Sam"
            expect(obj.name).to eq "Sam"
            expect(records).to eq [[1, obj]]
          end

          it "evaluates a parameter's default once" do
            target = Class.new do
              def initialize = @defaults = 0
              attr_reader :defaults

              def greet(name = next_default) = name
              def next_default = (@defaults += 1).to_s
            end
            wrapper.wrap(target, :greet, id: 1)

            obj = target.new
            expect(obj.greet).to eq "1"
            expect(obj.defaults).to eq 1
          end

          it "copies required parameters and reads no arguments at tier 1" do
            allow(Native.wrapper).to receive(:enter).and_call_original
            target = Class.new { def add(first, second) = first + second }
            wrapper.wrap(target, :add, id: 1)

            obj = target.new
            expect(obj.add(2, 3)).to eq 5
            expect(Native.wrapper).to have_received(:enter).with(1, obj)
          end

          it "refuses a call the method's parameters refuse before it is entered" do
            target = Class.new { def add(first, second) = first + second }
            wrapper.wrap(target, :add, id: 1)

            expect { target.new.add(2) }.to raise_error(ArgumentError)
            expect(records).to be_empty
          end

          it "copies the parameters of an operator and of a name one letter long, as of any name def can take" do
            allow(Native.wrapper).to receive(:enter).and_call_original
            target = Class.new do
              def +(other) = other + 1
              def x(number) = number * 2
            end
            wrapper.wrap(target, :+, id: 1)
            wrapper.wrap(target, :x, id: 2)

            obj = target.new
            expect([obj + 1, obj.x(2)]).to eq [2, 4]
            expect(Native.wrapper).to have_received(:enter).with(1, obj)
            expect(Native.wrapper).to have_received(:enter).with(2, obj)
          end

          it "hands leave the token alone below tier 3, with no result or exception to record" do
            allow(Native.wrapper).to receive(:leave).and_call_original
            allow(Trace).to receive(:record_before_native).and_return(:token)
            target = Class.new { def half(number) = number / 2 }
            wrapper.wrap(target, :half, id: 1)

            expect(target.new.half(4)).to eq 2
            expect(Native.wrapper).to have_received(:leave).with(:token)
          end

          it "writes a probed method as at tier 3, handing enter its arguments and leave its result" do
            allow(Native.wrapper).to receive(:enter).and_call_original
            allow(Native.wrapper).to receive(:leave).and_call_original
            allow(Trace).to receive(:record_before_native).and_return(:token)
            target = Class.new { def place(item, count = 1) = [item, count] }
            wrapper.wrap(target, :place, id: 1, probed: true)

            obj = target.new
            expect(obj.place("tea")).to eq ["tea", 1]
            expect(Native.wrapper).to have_received(:enter).with(1, obj, "tea")
            expect(Native.wrapper).to have_received(:leave).with(:token, ["tea", 1], nil, true)
          end

          context "at tier 2" do
            let(:tier) { 2 }

            it "still hands leave the token alone" do
              allow(Native.wrapper).to receive(:leave).and_call_original
              allow(Trace).to receive(:record_before_native).and_return(:token)
              target = Class.new { def half(number) = number / 2 }
              wrapper.wrap(target, :half, id: 1)

              expect(target.new.half(4)).to eq 2
              expect(Native.wrapper).to have_received(:leave).with(:token)
            end

            it "passes the positional arguments to record for tier-2 capture" do
              target = Class.new { def add(first, second) = first + second }
              wrapper.wrap(target, :add, id: 1)

              target.new.add(2, 3)
              expect(captured_args.first).to eq [2, 3]
            end

            it "passes the keyword arguments to record for kwargs capture" do
              target = Class.new { def page(limit:, offset:) = limit + offset }
              wrapper.wrap(target, :page, id: 1)

              target.new.page(limit: 10, offset: 5)
              expect(captured_kwargs.first).to eq(limit: 10, offset: 5)
            end

            it "hands required arguments to enter as they are, gathering nothing" do
              allow(Native.wrapper).to receive(:enter).and_call_original
              target = Class.new { def place(item, count, at:) = [item, count, at] }
              wrapper.wrap(target, :place, id: 1)

              obj = target.new
              expect(obj.place("tea", 2, at: 3)).to eq ["tea", 2, 3]
              expect(Native.wrapper).to have_received(:enter).with(1, obj, "tea", 2, at: 3)
              expect([captured_args.first, captured_kwargs.first]).to eq [["tea", 2], { at: 3 }]
            end

            it "takes a splat for a method with an optional parameter" do
              allow(Native.wrapper).to receive(:enter).and_call_original
              target = Class.new { def place(item, count = 1) = [item, count] }
              wrapper.wrap(target, :place, id: 1)

              obj = target.new
              expect(obj.place("tea")).to eq ["tea", 1]
              expect(Native.wrapper).to have_received(:enter).with(1, obj, "tea")
              expect(captured_args.first).to eq ["tea"]
            end
          end

          context "at tier 3" do
            let(:tier) { 3 }

            it "hands the return value and the exception to leave" do
              allow(Native.wrapper).to receive(:leave).and_call_original
              allow(Trace).to receive(:record_before_native).and_return(:token)
              target = Class.new do
                def half(number) = number / 2
              end
              wrapper.wrap(target, :half, id: 1)

              obj = target.new
              expect(obj.half(4)).to eq 2
              expect { obj.half(nil) }.to raise_error(NoMethodError)
              expect(Native.wrapper).to have_received(:leave).with(:token, 2, nil, true)
              expect(Native.wrapper).to have_received(:leave)
                .with(:token, nil, an_instance_of(NoMethodError), true)
            end

            it "tells leave when the call ended by neither returning nor raising" do
              allow(Native.wrapper).to receive(:leave).and_call_original
              allow(Trace).to receive(:record_before_native).and_return(:token)
              target = Class.new { def run = yield }
              wrapper.wrap(target, :run, id: 1)

              catch(:out) { target.new.run { throw :out } }
              expect(Native.wrapper).to have_received(:leave).with(:token, nil, nil, nil)
            end

            context "for a method of a name def cannot take" do
              let(:target) do
                halving = "half of"
                running = "run it"
                Class.new do
                  define_method(halving) { |number| number / 2 }
                  define_method(running) { |&block| block.call }
                end
              end

              before do
                allow(Native.wrapper).to receive(:leave).and_call_original
                wrapper.wrap(target, :"half of", id: 1)
                wrapper.wrap(target, :"run it", id: 2)
              end

              it "hands the return value and the exception to leave" do
                allow(Trace).to receive(:record_before_native).and_return(:token)
                obj = target.new

                expect(obj.public_send("half of", 4)).to eq 2
                expect { obj.public_send("half of", nil) }.to raise_error(NoMethodError)
                expect(Native.wrapper).to have_received(:leave).with(:token, 2, nil, true)
                expect(Native.wrapper).to have_received(:leave)
                  .with(:token, nil, an_instance_of(NoMethodError), true)
              end

              it "tells leave when the call ended by neither returning nor raising" do
                allow(Trace).to receive(:record_before_native).and_return(:token)

                catch(:out) { target.new.public_send("run it") { throw :out } }
                expect(Native.wrapper).to have_received(:leave).with(:token, nil, nil, nil)
              end

              it "asks nothing of leave for a call that was not entered, which has no place in the tree to give up" do
                expect(target.new.public_send("half of", 4)).to eq 2
                expect(Native.wrapper).not_to have_received(:leave)
              end
            end
          end

          context "at tier 4" do
            let(:tier) { 4 }

            it "hands the return value to leave as it does at tier 3" do
              allow(Native.wrapper).to receive(:leave).and_call_original
              allow(Trace).to receive(:record_before_native).and_return(:token)
              target = Class.new { def half(number) = number / 2 }
              wrapper.wrap(target, :half, id: 1)

              expect(target.new.half(4)).to eq 2
              expect(Native.wrapper).to have_received(:leave).with(:token, 2, nil, true)
            end
          end

          it "passes method_missing its arguments at tier 1, since the first names the call" do
            target = Class.new do
              def method_missing(name, *args) = [name, args]
              def respond_to_missing?(*) = true
            end
            wrapper.wrap(target, :method_missing, id: 4)

            expect(target.new.anything(1, 2)).to eq [:anything, [1, 2]]
            expect(captured_args.first).to eq [:anything, 1, 2]
          end

          it "wraps a class method, passing the class as receiver" do
            target = Class.new do
              def self.build(factor) = factor * 2
            end
            wrapper.wrap(target.singleton_class, :build, id: 3)

            expect(target.build(5)).to eq 10
            expect(records).to eq [[3, target]]
          end

          it "wraps an operator method" do
            target = Class.new do
              def +(other) = other + 1
            end
            wrapper.wrap(target, :+, id: 1)

            expect(target.new + 10).to eq 11
            expect(records).to match([[1, an_instance_of(target)]])
          end

          it "wraps a setter and an index assignment" do
            target = Class.new do
              attr_reader :store

              def initialize = @store = {}

              def name=(value)
                @store[:name] = value
              end

              def []=(key, value)
                @store[key] = value
              end
            end
            wrapper.wrap(target, :name=, id: 1)
            wrapper.wrap(target, :[]=, id: 2)

            obj = target.new
            obj.name = "Sam"
            obj[:age] = 3
            expect(obj.store).to eq(name: "Sam", age: 3)
            expect(records.map(&:first)).to eq [1, 2]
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

          it "stands the C wrapper in front of a method that reads its caller's frame" do
            Dir.mktmpdir do |dir|
              path = File.join(dir, "locator.rb")
              File.write(path, "class Locator\n  def self.called_from = caller_locations(1, 1).first.path\n" \
                               "  def self.plain = caller_locations(1, 1).size\nend\n")
              load path
              wrapper.wrap(Locator.singleton_class, :called_from, id: 1)
              wrapper.wrap(Locator.singleton_class, :plain, id: 2)

              expect(Locator.called_from).to eq __FILE__
              expect(records.map(&:first)).to eq [1]
            ensure
              Object.send(:remove_const, :Locator) if Object.const_defined?(:Locator)
            end
          end

          it "shows its frame in a backtrace, named for what it is" do
            target = Class.new { def fail_here = raise("boom") }
            wrapper.wrap(target, :fail_here, id: 1)

            frames = begin
              target.new.fail_here
            rescue RuntimeError => e
              e.backtrace
            end
            expect(frames.grep(/runtime_analysis wrapper/).size).to eq 1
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

          it "starts a new recording with nothing displaced, so that its wrappers have nothing to look up" do
            target = Class.new { def greet = "hi" }
            wrapper.wrap(target, :greet, id: 7)
            wrapper.unwrap(target, :greet, beneath: target.instance_method(:greet))

            expect { described_class.new(tier: tier) }.to change(DISPLACED, :size).from(1).to(0)
          end

          it "runs what it was dropped from when the name had the C wrapper before, for a method reading its caller" do
            Dir.mktmpdir do |dir|
              File.write(File.join(dir, "reader.rb"), "class Locator\n  def place = caller_locations(1, 1).size\nend\n")
              File.write(File.join(dir, "plain.rb"), "class Locator\n  def place = :plain\nend\n")
              load File.join(dir, "reader.rb")
              wrapper.wrap(Locator, :place, id: 1)
              wrapper.unwrap(Locator, :place, beneath: Locator.instance_method(:place))
              load File.join(dir, "plain.rb")
              plain = Locator.instance_method(:place)
              wrapper.wrap(Locator, :place, id: 2)
              handle = Kernel.instance_method(:method).bind_call(Locator.new, :place)
              wrapper.unwrap(Locator, :place, beneath: plain)
              Locator.define_method(:place) { :replacement }

              expect(handle.call).to eq :plain
            ensure
              Object.send(:remove_const, :Locator) if Object.const_defined?(:Locator)
            end
          end

          context "at tier 2, dropped while a handle on it is held" do
            let(:tier) { 2 }

            it_behaves_like "a wrapper dropped while a handle on it is held"
          end

          it "sets no constant on the module it prepends" do
            target = Class.new { def foo = 1 }
            wrapper.wrap(target, :foo, id: 1)

            expect(target.ancestors.find { |m| wrapper.own?(m) }.constants).to be_empty
          end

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
end
