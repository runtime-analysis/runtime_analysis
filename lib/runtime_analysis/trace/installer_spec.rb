# frozen_string_literal: true

require "runtime_analysis/trace/installer"
require "pp"

module RuntimeAnalysis
  module Trace
    class Installer
      RSpec.describe Installer, mutant_expression: %w[RuntimeAnalysis::Trace::Installer*
                                                      RuntimeAnalysis::Trace::Installer::Wrapping*] do
        subject(:installer) { described_class.new(registry: registry, inclusion: inclusion, wrapper: wrapper) }

        let(:registry) { Registry.new }
        let(:wrapper) { Mechanism.wrapper(Native.loaded? ? :native : :pure, tier: 1) }
        let(:here) { File.dirname(__FILE__) }

        def define_at(klass, source, file, line)
          klass.class_eval(source, file, line)
        end
        let(:inclusion) { Inclusion.new(included: [here]) }

        describe "what it answers for the rest of the tracer" do
          let(:patched) do
            Class.new do
              def value = 1
              def self.instance_method(_name) = :patched
            end
          end

          it "finds a method by Ruby's own lookup, whatever the class answers for itself" do
            expect(described_class.unpatched_method(patched, :value))
              .to eq Module.instance_method(:instance_method).bind_call(patched, :value)
          end

          it "says where a method was written, whatever the method answers for itself" do
            method = patched.new.method(:value).unbind
            method.define_singleton_method(:source_location) { :patched }

            expect(described_class.source_location(method)).to eq [__FILE__, __LINE__ - 14]
          end

          it "lists the class builders watched by default, in a list its asker may add to" do
            builders = described_class.default_builders

            expect(builders).to eq [[Data, :define], [Struct, :new]]
            expect(builders).not_to be_frozen
          end

          it "makes a registry whose ids carry on after the one before it" do
            previous = Registry.new
            previous.register(Object, :first, class_method: false, file: "app/foo.rb", line: 1)
            following = described_class.registry_after(previous)

            expect(following.register(Object, :second, class_method: false, file: "app/foo.rb", line: 2)).to eq 1
          end

          it "collects the method names the source in some directories calls" do
            Dir.mktmpdir do |dir|
              File.write(File.join(dir, "titles.rb"), "lessons.map(&:title)\n")

              expect(described_class.called_names([dir])).to eq Set[:lessons, :map, :title]
            end
          end

          it "hands the class builders to watch on to the watcher, with what hears each class they build" do
            allow(ClassBuilders).to receive(:watch)
            described_class.watch_builders([[Struct, :new]], installer)

            expect(ClassBuilders).to have_received(:watch).with([[Struct, :new]], installer)
          end

          it "answers the mixin of what the installer does about definitions it was not told of" do
            expect(Hook.unheard.instance_methods).to include(:overhear, :sweep_body, :never_wrapped)
          end

          it "answers the mixin that tells the installer each time a class body closes" do
            expect(described_class.body_sync.private_instance_methods).to include(:visibility_sync)
          end
        end

        it "registers and wraps a method defined in an included file" do
          target = Class.new { def value = 1 }
          installer.on_defined(target, :value, class_method: false)

          expect(registry.fetch(0).first).to eq :value
          expect(target.ancestors.any? { |m| wrapper.own?(m) }).to be true
        end

        context "when a definition is announced twice, as a class's own method_added calling super has it" do
          let(:target) { Class.new.tap { |klass| define_at(klass, "def value = 1", __FILE__, 1) } }

          before do
            allow(wrapper).to receive(:wrap).and_call_original
            installer.on_defined(target, :value, class_method: false)
          end

          it "wraps the method once" do
            installer.on_defined(target, :value, class_method: false)

            expect(wrapper).to have_received(:wrap).once
          end

          it "wraps it again once another body is written in the same place" do
            define_at(target, "def value = 2", __FILE__, 1)
            installer.on_defined(target, :value, class_method: false)

            expect(wrapper).to have_received(:wrap).twice
          end

          it "wraps it again once its body is another" do
            define_at(target, "def value = 2", __FILE__, __LINE__)
            installer.on_defined(target, :value, class_method: false)

            expect(wrapper).to have_received(:wrap).twice
          end
        end

        describe "the methods it never wrapped, of classes whose bodies closed in included files" do
          let(:target) { Class.new }

          def keeping(kind, *hooks)
            sources = hooks.map { |hook| "def #{hook}(name) = nil" }
            kind.new.tap { |keeper| sources.each { |source| define_at(keeper, source, "/elsewhere.rb", 1) } }
          end

          def defined_unheard(target, source)
            installer.body_closed(target, __FILE__)
            define_at(target, source, __FILE__, 7)
          end

          it "names each, with where it was written and whether it is a class method" do
            stub_const("Lesson", target)
            define_at(target, "def heard = 1", __FILE__, 3)
            defined_unheard(target, "def value = 1\ndef self.build = new")

            expect(installer.never_wrapped.map { |missed| missed.except(:kept_by) }).to eq [
              { class: "Lesson", method: :value, class_method: false, file: __FILE__, line: 7 },
              { class: "Lesson", method: :build, class_method: true, file: __FILE__, line: 8 }
            ]
          end

          it "names the class whose own hook Ruby would tell of an instance method ahead of the recorder's" do
            stub_const("Keeper", keeping(Class, "self.singleton_method_added", "self.method_added"))
            defined_unheard(Class.new(Keeper), "def value = 1")

            expect(installer.never_wrapped.map { |missed| missed[:kept_by] }).to eq ["Keeper.method_added"]
          end

          it "names the module whose hook Ruby would tell of a class method first" do
            stub_const("Keeping", keeping(Module, "singleton_method_added"))
            defined_unheard(Class.new { extend Keeping }, "def self.build = 1")

            expect(installer.never_wrapped.map { |missed| missed[:kept_by] }).to eq ["Keeping#singleton_method_added"]
          end

          it "leaves out a method written in a file that is not included" do
            installer.body_closed(target, __FILE__)
            define_at(target, "def written_elsewhere = 1", "/elsewhere.rb", 1)

            expect(installer.never_wrapped).to eq []
          end

          it "leaves out a class whose body closed in a file that is not included" do
            installer.body_closed(target, "/elsewhere.rb")
            define_at(target, "def value = 1", __FILE__, 1)

            expect(installer.never_wrapped).to eq []
          end

          context "with the library that adds pretty_inspect to Kernel included" do
            let(:library) { PP.instance_method(:pp).source_location.first }
            let(:inclusion) { Inclusion.new(included: [File.dirname(library)]) }

            it "leaves out Kernel, whose methods are never wrapped" do
              installer.body_closed(Kernel, library)

              expect(installer.never_wrapped).to eq []
              expect(Kernel.instance_method(:pretty_inspect).source_location.first).to eq library
            end
          end
        end

        it "discovers a class's singleton methods when its body closes, for a Ruby whose hook misses them" do
          target = Class.new { def self.build = 1 }
          installer.sweep_singletons(target)

          expect(registry.fetch(0).first(2)).to eq [:build, true]
          expect(registry.fetch(1)).to be_nil
          expect(target.singleton_class.ancestors.count { |m| wrapper.own?(m) }).to eq 1
        end

        it "discovers them when the body that closed is the class's `class << self`" do
          target = Class.new { def self.build = 1 }
          installer.sweep_singletons(target.singleton_class)

          expect(registry.fetch(0).first(2)).to eq [:build, true]
        end

        it "discovers none of the singleton methods a class inherits when its body closes" do
          parent = Class.new { def self.build = 1 }
          installer.sweep_singletons(Class.new(parent))

          expect(registry.size).to eq 0
        end

        context "with a class whose own hash raises, which cannot be a key in the recorder's tables" do
          let(:target) do
            Class.new do
              def self.hash = raise("no hash")
              def value = 1
            end
          end

          it "leaves its methods without a wrapper, and counts no fault of the recorder's" do
            installer.on_defined(target, :value, class_method: false)

            expect(registry.size).to eq 0
            expect(Failsafe.errors).to eq 0
          end

          it "lets it remove a method and change one's visibility, and counts no fault" do
            target.send(:private, :value)
            installer.resync(target)
            installer.on_removed(target, :value, class_method: false)

            expect(Failsafe.errors).to eq 0
          end
        end

        it "forgets a method that was removed, and has nothing to forget when its name is removed again" do
          target = Class.new { def value = 1 }
          installer.on_defined(target, :value, class_method: false)
          installer.on_removed(target, :value, class_method: false)

          expect { installer.on_removed(target, :value, class_method: false) }.not_to raise_error
          expect(target.new.value).to eq 1
        end

        it "has nothing to forget of a method it never wrapped" do
          target = Class.new { def value = 1 }

          expect { installer.on_removed(target, :value, class_method: false) }.not_to raise_error
        end

        it "defers wrapping while paused and wraps the backlog on resume" do
          target = Class.new { def value = 1 }
          installer.pause
          installer.on_defined(target, :value, class_method: false)

          expect(registry.fetch(0)).to be_nil
          expect(target.ancestors.any? { |m| wrapper.own?(m) }).to be false

          installer.resume
          expect(registry.fetch(0)&.first).to eq :value
          expect(target.ancestors.any? { |m| wrapper.own?(m) }).to be true
        end

        it "wraps a class method of the backlog as a class method" do
          target = Class.new { def self.build = 1 }
          installer.pause
          installer.on_defined(target, :build, class_method: true)
          installer.resume

          expect(registry.fetch(0).first(2)).to eq [:build, true]
        end

        it "wraps the rest of a reload's backlog when one of its methods was removed before the reload ended" do
          target = Class.new do
            def gone = 1
            def kept = 2
          end
          installer.pause
          installer.on_defined(target, :gone, class_method: false)
          installer.on_defined(target, :kept, class_method: false)
          target.send(:remove_method, :gone)
          installer.resume

          expect(registry.fetch(0)&.first).to eq :kept
          expect(registry.fetch(1)).to be_nil
        end

        it "defers a class method as a class method, and wraps what a second reload defers too" do
          target = Class.new { def self.build = 1 }
          installer.pause
          installer.on_defined(target, :build, class_method: true)
          installer.resume
          later = Class.new { def value = 1 }
          installer.pause
          installer.on_defined(later, :value, class_method: false)
          installer.resume

          expect([registry.fetch(0).first(2), registry.fetch(1).first(2)]).to eq [[:build, true], [:value, false]]
        end

        it "passes over a class whose own list of singleton methods raises as its body closes" do
          target = Class.new do
            def self.singleton_methods(*) = raise("no list")
            def self.build = 1
          end

          expect { installer.sweep_singletons(target) }.not_to raise_error
          expect(registry.fetch(0)).to be_nil
        end

        it "wraps synchronously again once resumed" do
          installer.pause
          installer.resume
          target = Class.new { def value = 1 }
          installer.on_defined(target, :value, class_method: false)

          expect(registry.fetch(0)&.first).to eq :value
        end

        it "skips a method whose file is not included" do
          elsewhere = Inclusion.new(included: %w[app])
          installer = described_class.new(registry: registry, inclusion: elsewhere, wrapper: wrapper)
          target = Class.new { def value = 1 }
          installer.on_defined(target, :value, class_method: false)

          expect(registry.fetch(0)).to be_nil
        end

        it "ignores definitions on its own wrapper modules" do
          target = Class.new { def value = 1 }
          installer.on_defined(target, :value, class_method: false)
          own = target.ancestors.find { |m| wrapper.own?(m) }

          installer.on_defined(own, :value, class_method: false)
          expect(registry.fetch(1)).to be_nil
        end

        it "reuses the id and refreshes the location when a method is redefined" do
          target = Class.new { def value = 1 }
          installer.on_defined(target, :value, class_method: false)
          define_at(target, "def value = 2", "#{here}/redef.rb", 7)
          installer.on_defined(target, :value, class_method: false)

          expect(registry.fetch(1)).to be_nil
          expect(registry.fetch(0).first(6)).to eq [:value, false, "#{here}/redef.rb", 7, nil, true]
        end

        it "still knows a copy is under way when a copy nested in it has ended" do
          during = nil
          described_class.copying do
            described_class.copying { nil }
            during = described_class.copying?
          end

          expect([during, described_class.copying?]).to eq [true, false]
        end

        it "knows no copy is under way once a class has been copied, on a thread that had made none" do
          installer.install
          expect(Thread.new { [Class.new.dup, described_class.copying?].last }.value).to be false
        end

        it "takes a copy under way on one fiber for no copy on another fiber of its thread" do
          elsewhere = described_class.copying { Fiber.new { described_class.copying? }.resume }

          expect(elsewhere).to be_nil
        end

        context "when the recorder itself fails to wrap a method" do
          let(:target) { Class.new { def boom = 1 } }

          before do
            allow(wrapper).to receive_messages(own?: false)
            allow(wrapper).to receive(:wrap).and_raise("kaboom")
          end

          after do
            Failsafe.strict = true
            Failsafe.reset
          end

          it "raises the fault in the gem's own specs, where it is a bug to be seen" do
            expect { installer.on_defined(target, :boom, class_method: false) }.to raise_error("kaboom")
          end

          it "counts a fault in forgetting a method, or in following its visibility, and the host goes on" do
            allow(wrapper).to receive(:wrap).and_call_original
            allow(wrapper).to receive_messages(own?: false)
            installer.on_defined(target, :boom, class_method: false)
            allow(wrapper).to receive(:resync_visibility).and_raise("kaboom")
            allow(wrapper).to receive(:unwrap).and_raise("kaboom")
            Failsafe.strict = false

            expect { installer.resync(target) }.to output(/an error inside the recorder was caught/).to_stderr
            installer.on_removed(target, :boom, class_method: false)
            expect(Failsafe.errors).to eq 2
          end

          it "counts a fault in wrapping one method of a reload's backlog, and wraps the rest" do
            attempts = 0
            allow(wrapper).to receive(:wrap).and_wrap_original do |original, *given, **options|
              (attempts += 1) == 1 ? raise("kaboom") : original.call(*given, **options)
            end
            later = Class.new { def fine = 1 }
            Failsafe.strict = false
            installer.pause
            installer.on_defined(target, :boom, class_method: false)
            installer.on_defined(later, :fine, class_method: false)

            expect { installer.resume }.to output(/an error inside the recorder was caught/).to_stderr
            expect([Failsafe.errors, wrapper.wrapped?(later)]).to eq [1, true]
          end

          it "counts the fault and leaves the host's definition unbroken" do
            Failsafe.strict = false

            expect { installer.on_defined(target, :boom, class_method: false) }
              .to output(/an error inside the recorder was caught/).to_stderr
            expect(Failsafe.errors).to eq 1
            expect(target.new.boom).to eq 1
          end
        end

        context "when asking whether its hook is told of a class method defined in a class body" do
          let(:hook) { Hook }
          let(:answers) { %i[@hears_singletons @heard] }

          around do |example|
            kept = answers.to_h { |answer| [answer, hook.instance_variable_get(answer)] }
            answers.each { |answer| hook.instance_variable_set(answer, nil) }
            example.run
          ensure
            kept.each { |answer, value| hook.instance_variable_set(answer, value) }
          end

          before { installer.install }

          it "defines one in a class of its own and is told of it, on a Ruby that tells the hook" do
            expect(hook.hears_singletons?).to be true
          end

          it "keeps the answer it has, a no as much as a yes, and does not ask again" do
            hook.instance_variable_set(:@hears_singletons, false)

            expect(hook.hears_singletons?).to be false
          end

          it "is told by its own class method and by no other" do
            hook.heard(:build)
            told_by_another = hook.instance_variable_get(:@heard)
            hook.heard(:__runtime_analysis_probe)

            expect([told_by_another, hook.instance_variable_get(:@heard)]).to eq [nil, true]
          end
        end

        describe "when a class body closes" do
          let(:body) do
            Class.new do
              def self.build = 1
              def value = 1
            end
          end

          def closed(hears_singletons:, path: "/elsewhere/code.rb")
            allow(Hook).to receive(:hears_singletons?).and_return(hears_singletons)
            installer.body_closed(body, path)
          end

          it "has what the body defined wrapped when it closed in an included file, were it heard or not" do
            closed(hears_singletons: true, path: __FILE__)

            expect([registry.fetch(0).first(2), registry.fetch(1).first(2)]).to eq [[:value, false], [:build, true]]
          end

          def closing_as_the_trace_point_does(body) = installer.body_closed(body)

          it "takes the file of the body for the one two frames up, where Ruby runs the body" do
            allow(Hook).to receive(:hears_singletons?).and_return(true)
            closing_as_the_trace_point_does(body)

            expect(registry.size).to eq 2
          end

          it "has the same wrapped when the body that closed is its `class << self`" do
            installer.body_closed(body.singleton_class, __FILE__)

            expect([registry.fetch(0).first(2), registry.fetch(1).first(2)]).to eq [[:value, false], [:build, true]]
          end

          it "has nothing wrapped when the body is that of one object's `class << object`" do
            alone = Object.new
            def alone.value = 1
            installer.body_closed(alone.singleton_class, __FILE__)

            expect(registry.size).to eq 0
            expect(Failsafe.errors).to eq 0
          end

          it "has the visibility of its methods read again, and no class method looked for where the hook hears them" do
            installer.on_defined(body, :value, class_method: false)
            body.send(:private, :value)
            hidden = body.private_method_defined?(:value)
            closed(hears_singletons: true)

            expect([hidden, body.private_method_defined?(:value)]).to eq [false, true]
            expect(registry.size).to eq 1
          end

          it "is swept for the class methods a Ruby's hook does not hear, as JRuby's does not" do
            closed(hears_singletons: false)

            expect(registry.fetch(0).first(2)).to eq [:build, true]
            expect(registry.size).to eq 1
          end
        end
      end
    end
  end
end
