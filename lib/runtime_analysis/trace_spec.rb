# frozen_string_literal: true

require "runtime_analysis/trace"

require "ripper"
require "tmpdir"
require "securerandom"
require "timeout"

module RuntimeAnalysis
  module Trace
    class SpyLogger
      attr_reader :calls, :entries, :returns, :answered, :kwargs

      def initialize
        @calls = []
        @entries = []
        @returns = []
        @answered = []
        @kwargs = []
      end

      def log_answered(**fields)
        @answered << fields
      end

      def log_call(path:, **fields)
        klass, name, file, line, class_method = path.frame
        @calls << fields.merge(called_class: klass, called_name: name, called_file: file, called_line: line,
                               called_class_method: class_method)
      end

      def log_kwargs(**fields)
        @kwargs << fields
      end

      def log_return(**fields)
        @returns << fields
      end

      def log_entry(**fields)
        @entries << fields
      end
    end

    module HostHooks
      HOOKS = %i[method_added method_removed method_undefined
                 singleton_method_added singleton_method_removed singleton_method_undefined].freeze

      class << self
        attr_accessor :heard

        def listen
          HOOKS.each { |hook| define(hook) } unless Module.private_method_defined?(:singleton_method_added, false)
          self.heard = []
        end

        def define(hook)
          Module.define_method(hook) { |*names| HostHooks.heard&.push([self, hook, *names]) }
          Module.send(:private, hook)
        end
      end
    end

    TRACED = %w[RuntimeAnalysis::Trace RuntimeAnalysis::Trace.unwrapped RuntimeAnalysis::Trace::Installer*
                RuntimeAnalysis::Trace::Installer::Wrapping*
                RuntimeAnalysis::Trace::Mechanism* RuntimeAnalysis::Trace::Recorder*
                RuntimeAnalysis::Trace::Mechanism::RubyWrapper* RuntimeAnalysis::Trace::Mechanism::PureWrapper*
                RuntimeAnalysis::Trace::Hold::Requests* RuntimeAnalysis::Trace::Configuration::Capturing*].freeze

    RSpec.shared_examples "tracing through a wrapper" do |sweeps: false|
      let(:logger) { SpyLogger.new }

      around do |example|
        Dir.mktmpdir do |dir|
          @dir = File.realpath(dir)
          example.run
        end
      end

      before do
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism))
      end
      after { described_class.stop }

      def define_at(klass, source, file, line = 1)
        klass.class_eval(source, file, line)
      end

      def load_class(body)
        name = "TraceFixture#{SecureRandom.hex(6)}"
        path = File.join(@dir, "#{name.downcase}.rb")
        File.write(path, "class #{name}\n#{body}\nend\n")
        load path
        [Object.const_get(name), path]
      end

      context "with a gem included" do
        let(:app) { File.join(@dir, "app") }
        let(:gem) { File.join(@dir, "gems", "shout-1.0") }
        let(:suffix) { SecureRandom.hex(6) }
        let(:shout) { "Shout#{suffix}" }
        let(:depth) { 1 }
        let(:called) { Set[:loud, :decorate, :twice, :frame] }
        let(:library) do
          <<~RUBY
            module #{shout}
              def self.loud(text) = decorate(text.upcase)
              def self.decorate(text) = frame(text + "!")
              def self.frame(text) = text
              def self.quiet(text) = text.downcase
              def self.twice = 2.times { yield }
              def self.unnamed(text) = loud(text)
            end
          RUBY
        end

        def load_into(directory, source)
          path = File.join(directory, "#{SecureRandom.hex(6)}.rb")
          FileUtils.mkdir_p(directory)
          File.write(path, source)
          load path
        end

        def record(greeter)
          load_into(app, "class Greeter#{suffix}\n#{greeter}\nend\n")
          Object.const_get("Greeter#{suffix}").new
        end

        def recorded
          logger.calls.map { |call| call[:called_name] }
        end

        before do
          described_class.stop
          described_class.start(logger: logger, inclusion: Inclusion.new(included: [app], gems: { gem => depth }),
                                called: called, capture: Capture.new(mechanism: mechanism))
          load_into(gem, library)
        end

        it "records the gem method the app's own code calls, and not what the gem calls inside itself" do
          greeter = record("  def greet(name) = #{shout}.loud(name)")

          expect(greeter.greet("sam")).to eq "SAM!"
          expect(recorded).to eq %i[greet loud]
        end

        it "does not record a gem method called with none of the app's code above it" do
          Object.const_get(shout).loud("sam")

          expect(recorded).to eq []
        end

        it "leaves a gem method the app's source never names without a wrapper" do
          greeter = record("  def whisper(name) = #{shout}.quiet(name)")

          expect(greeter.whisper("SAM")).to eq "sam"
          expect(recorded).to eq [:whisper]
        end

        it "does not take a call the gem makes from one of its unwrapped methods for the app's own" do
          greeter = record("  def greet(name) = #{shout}.unnamed(name)")

          expect(greeter.greet("sam")).to eq "SAM!"
          expect(recorded).to eq [:greet]
        end

        it "starts counting again when the gem calls back into the app" do
          greeter = record("  def run = #{shout}.twice { step }\n  def step = #{shout}.loud('a')")
          greeter.run

          expect(recorded).to eq %i[run twice step loud step loud]
        end

        context "two calls deep" do
          let(:depth) { 2 }

          it "records the call the gem makes inside itself too, and stops there" do
            record("  def greet(name) = #{shout}.loud(name)").greet("sam")

            expect(recorded).to eq %i[greet loud decorate]
          end
        end

        it "passes over a module whose own list of methods raises, and wraps the rest" do
          described_class.stop
          early = "Early#{suffix}"
          load_into(gem, "module #{early}\n  def self.loud(text) = text.upcase\nend\n")
          hostile = Module.new { def self.instance_methods(*) = raise("no list") }
          described_class.start(logger: logger, inclusion: Inclusion.new(included: [app], gems: { gem => 1 }),
                                called: called, capture: Capture.new(mechanism: mechanism))

          expect { described_class.sweep }.not_to raise_error
          expect(record("  def greet(name) = #{early}.loud(name)").greet("sam")).to eq "SAM"
          expect(recorded).to eq %i[greet loud]
          expect(hostile).to be_a(Module)
        end

        if sweeps
          it "passes over a frozen module and an object that answers nothing, and wraps the rest" do
            described_class.stop
            silent = BasicObject.new
            load_into(gem, "module Frozen#{suffix}\n  def self.loud(text) = text\n  freeze\nend\n")
            load_into(gem, "module Early#{suffix}\n  def self.loud(text) = text.upcase\nend\n")
            described_class.start(logger: logger, inclusion: Inclusion.new(included: [app], gems: { gem => 1 }),
                                  called: called, capture: Capture.new(mechanism: mechanism))

            expect { described_class.sweep }.not_to raise_error
            expect(record("  def greet(name) = Early#{suffix}.loud(name)").greet("sam")).to eq "SAM"
            expect(recorded).to eq %i[greet loud]
            expect(silent.__id__).to be_an(Integer)
          end

          it "wraps a gem's method where it is defined and nowhere else: not on an heir, nor the app's own" do
            described_class.stop
            load_into(gem, <<~RUBY)
              class Early#{suffix}
                def loud(text) = decorate(text)

                private

                def decorate(text) = text.upcase
              end
              class Heir#{suffix} < Early#{suffix}
              end
            RUBY
            load_into(app, "class Quiet#{suffix}\n  def plain = 1\nend\n")
            described_class.start(logger: logger, inclusion: Inclusion.new(included: [app], gems: { gem => 2 }),
                                  called: called, capture: Capture.new(mechanism: mechanism))
            described_class.sweep
            Object.const_get("Quiet#{suffix}").new.plain

            expect(Object.const_get("Heir#{suffix}").ancestors.count { |mod| described_class.wraps?(mod) }).to eq 1
            expect(recorded).to eq []
          end

          it "adds no class to the process when it looks through it again" do
            described_class.sweep
            GC.disable
            before = ObjectSpace.each_object(Module).count
            described_class.sweep

            expect(ObjectSpace.each_object(Module).count).to eq before
          ensure
            GC.enable
          end

          it "looks through nothing when the app's source was not read for the names it calls" do
            described_class.stop
            load_into(gem, "module Early#{suffix}\n  def self.loud(text) = text.upcase\nend\n")
            described_class.start(logger: logger, inclusion: Inclusion.new(included: [app], gems: { gem => 1 }),
                                  capture: Capture.new(mechanism: mechanism))

            expect { described_class.sweep }.not_to raise_error
            expect(record("  def greet(name) = Early#{suffix}.loud(name)").greet("sam")).to eq "SAM"
            expect(recorded).to eq %i[greet]
          end
        end

        it "wraps a gem's instance methods that were defined before recording started, private ones too" do
          described_class.stop
          early = "Early#{suffix}"
          load_into(gem, <<~RUBY)
            class #{early}
              def loud(text) = decorate(text)

              private

              def decorate(text) = text.upcase
            end
          RUBY
          described_class.start(logger: logger, inclusion: Inclusion.new(included: [app], gems: { gem => 2 }),
                                called: called, capture: Capture.new(mechanism: mechanism))
          described_class.sweep

          expect(record("  def greet(name) = #{early}.new.loud(name)").greet("sam")).to eq "SAM"
          expect(recorded).to eq %i[greet loud decorate]
        end

        it "looks through nothing that was defined before recording started when no gem is included" do
          described_class.stop
          load_into(app, "class Quiet#{suffix}\n  def loud = 1\nend\n")
          described_class.start(logger: logger, inclusion: Inclusion.new(included: [app]), called: called,
                                capture: Capture.new(mechanism: mechanism))
          described_class.sweep
          Object.const_get("Quiet#{suffix}").new.loud

          expect(recorded).to eq []
        end

        it "keeps recording past a gem's plain object with a singleton method of a called name" do
          load_into(gem, "STATE_#{suffix} = Object.new\ndef STATE_#{suffix}.loud(text) = text\n")
          described_class.sweep

          expect(record("  def greet(name) = #{shout}.loud(name)").greet("sam")).to eq "SAM!"
          expect([described_class.enabled?, recorded]).to eq [true, %i[greet loud]]
          expect(Object.const_get("STATE_#{suffix}").loud("x")).to eq "x"
        end

        it "wraps a gem method that was defined before recording started" do
          described_class.stop
          early = "Early#{suffix}"
          load_into(gem, "module #{early}\n  def self.loud(text) = text.upcase\nend\n")
          described_class.start(logger: logger, inclusion: Inclusion.new(included: [app], gems: { gem => 1 }),
                                called: called, capture: Capture.new(mechanism: mechanism))
          described_class.sweep

          expect(record("  def greet(name) = #{early}.loud(name)").greet("sam")).to eq "SAM"
          expect(recorded).to eq %i[greet loud]
        end
      end

      it "records the name a method_missing was asked for, which is all that tells its calls apart" do
        klass, = load_class(<<~RUBY)
          def method_missing(name, *) = name.start_with?("payload_") ? name.length : super
          def respond_to_missing?(name, include_private = false) = name.start_with?("payload_") || super
        RUBY
        event = klass.new
        event.payload_type
        event.payload_id

        expect(logger.calls.last(2).map { |call| call[:called_name] }).to eq %i[method_missing method_missing]
        expect(logger.answered.map { |row| row[:name] }).to eq %i[payload_type payload_id]
        expect(logger.answered.map { |row| row.values_at(:stack_uuid, :step) })
          .to eq(logger.calls.last(2).map { |call| call.values_at(:stack_uuid, :step) })
      end

      it "records no name for a method_missing called by hand with none to give" do
        klass, = load_class("  def method_missing(name = :nothing, *) = name\n  def respond_to_missing?(*) = true")

        expect(klass.new.send(:method_missing)).to eq :nothing
        expect(logger.calls.last).to include(called_name: :method_missing)
        expect(logger.answered).to eq []
      end

      it "records no such name for any other method" do
        klass, = load_class("  def echo(name) = name")
        klass.new.echo(:payload_type)

        expect(logger.answered).to eq []
      end

      it "wraps and records a call to an instance method" do
        klass, path = load_class("  def double(n) = n * 2")
        expect(klass.new.double(3)).to eq 6

        expect(logger.calls.last).to include(
          called_name: :double, called_class: klass.name,
          called_class_method: false, called_file: path
        )
      end

      it "leaves a method a traced file adds to Kernel unwrapped, so Kernel.dup keeps its methods" do
        skip "JRuby's Kernel.dup loses its methods once prism is loaded, gem or no gem" if RUBY_ENGINE == "jruby"

        path = File.join(@dir, "kernel_patch.rb")
        File.write(path, "module Kernel\n  def trace_fixture_probe = :probe\nend\n")
        load path

        expect(trace_fixture_probe).to eq :probe
        expect(Kernel.dup.instance_methods(false)).to include(:to_s)
        expect(logger.calls.map { |call| call[:called_name] }).not_to include(:trace_fixture_probe)
      ensure
        Kernel.send(:remove_method, :trace_fixture_probe) if Kernel.method_defined?(:trace_fixture_probe)
      end

      it "leaves the methods a copy receives from its source unwrapped, so the copy stays editable" do
        described_class.stop
        klass, = load_class("  def a = 1\n  def z = 2\n  def to_s = \"copied\"")
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism))
        copy = klass.dup
        clone = klass.clone(freeze: false)

        expect { copy.class_eval { undef_method :z } }.not_to raise_error
        expect { copy.class_eval { undef_method :to_s } }.not_to raise_error
        expect { clone.class_eval { undef_method :z } }.not_to raise_error
      end

      it "leaves a copy made past the class's own dup unwrapped, as C code makes one" do
        described_class.stop
        klass, = load_class("  def a = 1\n  def z = 2")
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism))
        copy = Kernel.instance_method(:dup).bind_call(klass)

        expect { copy.class_eval { undef_method :z } }.not_to raise_error
      end

      it "hands clone the keywords it was called with" do
        klass, = load_class("  def a = 1")

        expect(klass.clone(freeze: true)).to be_frozen
      end

      it "still tells a hook the program has on Module of every definition and removal" do
        heard = HostHooks.listen
        klass, = load_class("  def a = 1\n  def b = 2\n  def self.c = 3\n  def self.d = 4")
        klass.remove_method(:a)
        klass.undef_method(:b)
        klass.singleton_class.remove_method(:c)
        klass.singleton_class.undef_method(:d)

        expect(heard.filter_map { |mod, *rest| rest if mod == klass }).to eq [
          %i[method_added a], %i[method_added b], %i[singleton_method_added c], %i[singleton_method_added d],
          %i[method_removed a], %i[method_undefined b], %i[singleton_method_removed c],
          %i[singleton_method_undefined d]
        ]
      ensure
        HostHooks.heard = nil
      end

      it "keeps an alias made after wrapping on the original method, and records it" do
        klass, = load_class("  def on(x) = :orig\n  alias __on on\n  private :__on")

        expect(klass.new.send(:__on, 1)).to eq :orig
        expect(klass.private_method_defined?(:__on)).to be true
        expect(logger.calls.map { |call| call[:called_name] }).to include(:__on)
      end

      it "restores a method that a self-alias after its def replaced with the wrapper" do
        klass, = load_class("  def on = :orig\n  alias_method :on, :on")

        expect(klass.new.on).to eq :orig
        expect(logger.calls.last).to include(called_name: :on)
      end

      it "restores a private method that a self-alias replaced with the wrapper, and leaves it private" do
        klass, = load_class("  private\n\n  def on = :orig\n  alias_method :on, :on")

        expect(klass.new.send(:on)).to eq :orig
        expect(klass.private_method_defined?(:on)).to be true
        expect(logger.calls.last).to include(called_name: :on)
      end

      it "restores a protected method that a self-alias replaced with the wrapper, and leaves it protected" do
        klass, = load_class("  protected\n\n  def on = :orig\n  alias_method :on, :on")

        expect(klass.new.send(:on)).to eq :orig
        expect(klass.protected_method_defined?(:on)).to be true
      end

      it "restores a self-aliased method in a class whose own method_added removes another meanwhile" do
        klass, = load_class(<<~RUBY)
          def self.method_added(name)
            (@added ||= []) << name
            super
            return unless @added.count(:on) == 3 && !@removed

            @removed = true
            remove_method(:spare)
          end

          def spare = :spare
          def on = :orig
          alias_method :on, :on
        RUBY
        object = klass.new

        expect(object.on).to eq :orig
        expect(object.respond_to?(:spare)).to be false
        expect { object.spare }.to raise_error(NoMethodError, /undefined method/)
        expect(logger.calls.map { |call| call[:called_name] }).not_to include(:spare)

        define_at(klass, "def spare = :again", File.join(@dir, "again.rb"))
        expect(object.spare).to eq :again
        expect(logger.calls.last).to include(called_name: :spare)
      end

      context "with a class whose own method_added keeps one name to itself" do
        let(:keeper) do
          load_class(<<~RUBY).first
            def self.method_added(name)
              super unless name == :template
            end

            def template = part
            def part = :part
          RUBY
        end

        it "records the method that was kept back, and what it calls beneath it" do
          object = keeper.new
          logger.calls.clear

          expect(object.template).to eq :part
          expect(logger.calls.map { |call| call.values_at(:called_class, :called_name) })
            .to eq [[keeper.name, :template], [keeper.name, :part]]
        end

        it "records the same method of a subclass" do
          child = Class.new(keeper)
          define_at(child, "def template = [part]", File.join(@dir, "child.rb"))

          object = child.new
          logger.calls.clear

          expect(object.template).to eq [:part]
          expect(logger.calls.first).to include(called_name: :template, called_file: File.join(@dir, "child.rb"))
        end

        it "records a class method kept back by the class's own singleton_method_added" do
          klass, = load_class(<<~RUBY)
            def self.singleton_method_added(name)
              super unless name == :build
            end

            def self.build = new
          RUBY

          expect(klass.build).to be_a(klass)
          expect(logger.calls.last).to include(called_name: :build, called_class_method: true)
        end

        it "hears a module that keeps a name back for the classes it extends" do
          name = "TraceFixture#{SecureRandom.hex(6)}"
          path = File.join(@dir, "#{name.downcase}.rb")
          File.write(path, <<~RUBY)
            module #{name}
              def method_added(name) = nil
            end

            class #{name}User
              extend #{name}

              def template = :made
            end
          RUBY
          load path

          expect(Object.const_get("#{name}User").new.template).to eq :made
          expect(logger.calls.last).to include(called_name: :template)
        end

        it "wraps at the end of the class body what a class that hears of no definition at all defined" do
          klass, = load_class(<<~RUBY)
            def self.singleton_method_added(name) = nil
            def self.method_added(name) = nil
            def self.build = new
            def template = :made
          RUBY

          expect(klass.build.template).to eq :made
          expect(logger.calls.map { |call| call.values_at(:called_name, :called_class_method) })
            .to eq [[:build, true], [:template, false]]
        end

        it "wraps what such a class defined in the body of its `class << self` as that body ends" do
          klass, = load_class(<<~RUBY)
            def self.singleton_method_added(name) = nil

            class << self
              def build = new
            end
          RUBY

          expect(klass.build).to be_a(klass)
          expect(logger.calls.map { |call| call.values_at(:called_class, :called_name, :called_class_method) })
            .to eq [[klass.name, :build, true]]
        end

        it "has nothing to wrap as the body of one object's `class << object` ends" do
          klass, = load_class(<<~RUBY)
            ONE = Object.new
            class << ONE
              def alone = :made
            end
          RUBY

          expect(klass.const_get(:ONE).alone).to eq :made
          expect(logger.calls).to eq []
          expect(Failsafe.errors).to eq 0
        end

        it "lists the methods it left without a wrapper, with nobody to name when no hook kept them back" do
          klass, path = load_class("  def on = :made")
          described_class.stop
          define_at(klass, "def late = :made", path, 7)

          expect(described_class.never_wrapped)
            .to eq [{ class: klass.name, method: :late, class_method: false, file: path, line: 7, kept_by: nil }]
        end

        context "built with no class body to end" do
          let(:built) { Class.new }
          let(:source) { File.join(@dir, "built.rb") }

          it "records the instance method its own method_added kept back" do
            define_at(built, "def self.method_added(name) = nil\ndef template = :made", source)

            expect(built.new.template).to eq :made
            expect(logger.calls.last).to include(called_name: :template)
          end

          it "records the class method its own singleton_method_added kept back" do
            define_at(built, "def self.singleton_method_added(name) = (super unless name == :build)", source)
            define_at(built, "def self.build = :made", source)

            expect(built.build).to eq :made
            expect(logger.calls.last).to include(called_name: :build)
          end

          it "puts nothing ahead of a class that defines no such hook" do
            define_at(built, "def self.build = :made", source)
            ahead = built.singleton_class.ancestors.take_while { |mod| !mod.equal?(built.singleton_class) }

            expect(ahead.count { |mod| described_class.wraps?(mod) }).to eq ahead.size
          end
        end

        it "hears what is defined after the body of such a class has closed" do
          klass, = load_class("  def self.singleton_method_added(name) = nil\n  def self.method_added(name) = nil")
          define_at(klass, "def later = :made", File.join(@dir, "later.rb"))

          expect(klass.new.later).to eq :made
          expect(logger.calls.last).to include(called_name: :later)
        end

        it "leaves alone, as its body closes, the methods a class has from files that are not recorded" do
          klass, = load_class(<<~RUBY)
            class_eval("def elsewhere = :made", "/elsewhere/code.rb")
            def self.method_added(name) = nil
          RUBY

          expect(klass.new.elsewhere).to eq :made
          expect(logger.calls).to eq []
        end

        context "with such a class loaded before recording began" do
          let(:deaf) { "def self.singleton_method_added(name) = nil\ndef self.method_added(name) = nil" }
          let(:early) { Class.new.tap { |klass| klass.class_eval(deaf) } }
          let(:keeping) { Module.new { module_eval("def method_added(name) = nil", __FILE__, __LINE__) } }
          let(:extended) { Class.new.extend(keeping) }

          let(:frozen) { Class.new.tap { |klass| klass.class_eval(deaf) }.freeze }
          let(:hookless) { Class.new.tap { |klass| klass.singleton_class.send(:undef_method, :method_added) } }

          before do
            described_class.stop
            early
            extended
            frozen
            hookless
            described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                                  capture: Capture.new(mechanism: mechanism))
            described_class.sweep
          end

          it "records the name its subclass defines afterwards" do
            child = Class.new(early)
            define_at(child, "def template = :made", File.join(@dir, "child.rb"))

            expect(child.new.template).to eq :made
            expect(logger.calls.last).to include(called_name: :template)
          end

          it "leaves a frozen one as it is, and one that answers no such hook at all" do
            expect([frozen, hookless].map { |klass| klass.singleton_class.ancestors.first })
              .to eq [frozen.singleton_class, hookless.singleton_class]
          end

          it "records the name a class that had extended such a module defines afterwards" do
            define_at(extended, "def template = :made", File.join(@dir, "extended.rb"))

            expect(extended.new.template).to eq :made
            expect(logger.calls.last).to include(called_name: :template)
          end
        end
      end

      it "wraps the rest of a reload's methods after a class that kept a removal to itself announces the name" do
        klass, = load_class("  def self.method_removed(name) = nil\n  def gone = 1")
        klass.send(:remove_method, :gone)
        described_class.pause_discovery
        klass.send(:method_added, :gone)
        define_at(klass, "def late = 2", File.join(@dir, "late.rb"))
        described_class.resume_discovery

        expect(klass.new.late).to eq 2
        expect(logger.calls.last).to include(called_name: :late)
      end

      it "fails a handle on a wrapper as Ruby does, for a class that kept a removal to itself and undefined the name" do
        klass, = load_class("  def self.method_removed(name) = nil\n  def gone = 1")
        handle = Kernel.instance_method(:method).bind_call(klass.new, :gone)
        klass.remove_method(:gone)
        klass.send(:method_added, :gone)
        klass.undef_method(:gone)

        expect { handle.call }.to raise_error(NoMethodError, /super: no superclass method [`']gone'/)
      end

      it "wraps the rest of a reload's methods when the removal kept back uncovers a parent's wrapper" do
        parent, = load_class("  def self.name_of = :parent")
        child_path = File.join(@dir, "child_#{SecureRandom.hex(4)}.rb")
        File.write(child_path, <<~RUBY)
          class #{parent.name}Child < #{parent.name}
            def self.singleton_method_removed(name) = nil
            def self.name_of = :child
            def name_of = :instance
          end
        RUBY
        load child_path
        child = Object.const_get("#{parent.name}Child")
        child.singleton_class.send(:remove_method, :name_of)
        described_class.pause_discovery
        child.send(:singleton_method_added, :name_of)
        define_at(child, "def late = 2", File.join(@dir, "late.rb"))
        described_class.resume_discovery

        expect(child.name_of).to eq :parent
        expect(child.new.late).to eq 2
        expect(logger.calls.last).to include(called_name: :late)
      end

      it "restores the copy module_function makes of a wrapped method" do
        name = "TraceFixture#{SecureRandom.hex(6)}"
        path = File.join(@dir, "#{name.downcase}.rb")
        File.write(path, "module #{name}\n  def ping = :pong\n  module_function :ping\nend\n")
        load path

        expect(Object.const_get(name).ping).to eq :pong
        expect(logger.calls.last).to include(called_name: :ping, called_class_method: true)
      end

      it "leaves a module's own method alone beside a wrapped instance method of the same name" do
        name = "TraceFixture#{SecureRandom.hex(6)}"
        path = File.join(@dir, "#{name.downcase}.rb")
        File.write(path, "module #{name}\n  def ping = :instance\n  def self.ping = :own\nend\n")
        load path

        expect(Object.const_get(name).ping).to eq :own
      end

      it "wraps the copy module_function makes of a method that was defined before recording started" do
        described_class.stop
        name = "TraceFixture#{SecureRandom.hex(6)}"
        path = File.join(@dir, "#{name.downcase}.rb")
        File.write(path, "module #{name}\n  def ping = :pong\nend\n")
        load path
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism))
        Object.const_get(name).send(:module_function, :ping)

        expect(Object.const_get(name).ping).to eq :pong
        expect(logger.calls.last).to include(called_name: :ping, called_class_method: true)
      end

      it "leaves the instance method that module_function made private, private" do
        name = "TraceFixture#{SecureRandom.hex(6)}"
        path = File.join(@dir, "#{name.downcase}.rb")
        File.write(path, "module #{name}\n  def ping = :pong\n  module_function :ping\nend\n")
        load path
        host = Class.new.include(Object.const_get(name)).new

        expect { host.ping }.to raise_error(NoMethodError, /private method/)
        expect(host.send(:ping)).to eq :pong
      end

      it "records nothing of a call's arguments unless a higher tier is asked for" do
        klass, = load_class("  def double(n) = n * 2")
        klass.new.double(3)

        expect(logger.calls.last).to include(called_name: :double, arg_classes: nil)
      end

      it "hears nothing of a class body that closes once recording has stopped" do
        described_class.stop
        expect(described_class.instance_variable_get(:@installer)).not_to receive(:resync)

        load_class("  def on = 1")
      end

      it "wraps nothing while discovery is paused, and what was defined meanwhile when it resumes" do
        described_class.pause_discovery
        klass, = load_class("  def late = 2")
        klass.new.late
        expect(logger.calls).to be_empty

        described_class.resume_discovery
        klass.new.late
        expect(logger.calls.map { |call| call[:called_name] }).to eq [:late]
      end

      it "says which modules are its wrappers" do
        klass, = load_class("  def on = :orig")
        wrapper = klass.ancestors.first

        expect([klass, wrapper].map { |mod| described_class.wraps?(mod) }).to eq [false, true]
      end

      it "copies the wrapped method when a define_method is handed a wrapper, bound or not" do
        skip "define_method is read through by the extension's C lookups, which this Ruby has not" unless Native.loaded?
        klass, = load_class("  def on = :orig")
        bound = klass.new.method(:on)
        klass.define_method(:bound, bound)
        klass.define_method(:unbound, bound.unbind)
        klass.new.define_singleton_method(:mine, bound)

        expect([klass.new.bound, klass.new.unbound]).to eq %i[orig orig]
      end

      it "leaves a define_method that is handed a lambda, or a block, as it is" do
        klass, = load_class("  def on = :orig")
        object = klass.new
        klass.define_method(:twice, ->(number) { number * 2 })
        object.define_singleton_method(:thrice) { |number| number * 3 }
        object.define_singleton_method(:half, ->(number) { number / 2 })

        expect([object.twice(2), object.thrice(2), object.half(2)]).to eq [4, 6, 1]
      end

      it "answers for the wrapped method when its wrapper is asked unbound" do
        klass, path = load_class("  def call(event) = event")
        unbound = klass.new.method(:call).unbind

        expect([unbound.arity, unbound.parameters, unbound.source_location]).to eq [1, [%i[req event]], [path, 2]]
      end

      it "answers for the wrapped method when asked its arity, parameters and source location" do
        klass, path = load_class("  def call(event) = event")
        method = klass.new.method(:call)

        expect([method.arity, method.parameters, method.source_location]).to eq [1, [%i[req event]], [path, 2]]
        expect(klass.instance_method(:call).arity).to eq 1
      end

      it "answers for the method as it is now when it was redefined after recording stopped" do
        klass, = load_class("  def call(event) = event")
        described_class.stop
        later = File.join(@dir, "later.rb")
        File.write(later, "class #{klass.name}\n  def call(first, second) = [first, second]\nend\n")
        load later

        expect([klass.instance_method(:call).arity, klass.new.method(:call).source_location]).to eq [2, [later, 2]]
      end

      it "hands out the method the class wrote, whether any of its methods or a public one is asked for" do
        klass, = load_class("  def call(event) = event")
        owners = %i[instance_method public_instance_method].map { |reader| klass.public_send(reader, :call).owner }

        expect(owners).to eq [klass, klass]
      end

      it "hands out the wrapped method, not the wrapper, when a method is fetched to be copied" do
        name = "TraceFixture#{SecureRandom.hex(6)}"
        path = File.join(@dir, "#{name.downcase}.rb")
        File.write(path, "module #{name}\n  def compiled = :value\nend\n")
        load path
        owner = Module.new
        owner.define_method(:email, Object.const_get(name).instance_method(:compiled))

        expect(Class.new { include owner }.new.email).to eq :value
      end

      it "does not mistake a C method aliased back over a wrapped name for a copy of the wrapper" do
        klass, = load_class("")
        klass.singleton_class.alias_method :saved_new, :new
        stub_path = File.join(@dir, "stub_#{SecureRandom.hex(4)}.rb")
        File.write(stub_path, "#{klass.name}.define_singleton_method(:new) { :stubbed }\n")
        load stub_path
        expect(klass.new).to eq :stubbed

        klass.singleton_class.alias_method :new, :saved_new

        expect(klass.new).to be_a(klass)
      end

      it "saves the current method, not a stale one, when a restored name is saved and stubbed again" do
        klass, = load_class("")
        stub_path = File.join(@dir, "stub_#{SecureRandom.hex(4)}.rb")
        File.write(stub_path, "#{klass.name}.define_singleton_method(:new) { :stubbed }\n")

        2.times do
          klass.singleton_class.alias_method :saved_new, :new
          load stub_path
          klass.singleton_class.alias_method :new, :saved_new
          klass.singleton_class.send(:undef_method, :saved_new)
        end

        expect(klass.new).to be_a(klass)
      end

      it "defines the wrapped method, not the wrapper, when handed a method object" do
        skip "define_method is read through by the extension's C lookups, which this Ruby has not" unless Native.loaded?

        name = "TraceFixture#{SecureRandom.hex(6)}"
        path = File.join(@dir, "#{name.downcase}.rb")
        File.write(path, "module #{name}\n  def self.html4 = :doc\nend\n")
        load path
        mod = Object.const_get(name)
        mod.singleton_class.define_method(:html, mod.method(:html4))
        mod.define_singleton_method(:html5, mod.method(:html4))

        expect([mod.html, mod.html5]).to eq %i[doc doc]
      end

      it "drops its wrapper when the wrapped method is removed, so the call reaches what lies beneath" do
        klass, = load_class("  def self.x = :real")
        const = "TraceStub#{SecureRandom.hex(6)}"
        stub_mod = Object.const_set(const, Module.new)
        klass.singleton_class.prepend(stub_mod)
        stub_path = File.join(@dir, "#{const.downcase}.rb")
        File.write(stub_path, "#{const}.define_method(:x) { :stub }\n")
        load stub_path
        expect(klass.x).to eq :stub

        stub_mod.send(:remove_method, :x)

        expect(klass.x).to eq :real
      end

      def load_module(body)
        name = "TraceFixture#{SecureRandom.hex(6)}"
        path = File.join(@dir, "#{name.downcase}.rb")
        File.write(path, "module #{name}\n#{body}\nend\n")
        load path
        Object.const_get(name)
      end

      it "keeps a module's method working after rspec-mocks stubs it and puts it back" do
        clock = load_module("  def self.now = :real")
        allow(clock).to receive(:now).and_return(:stubbed)
        expect(clock.now).to eq :stubbed

        SpecFramework.forget_stubs_on(clock)
        logger.calls.clear

        expect(clock.now).to eq :real
        expect(logger.calls.map { |call| call[:called_name] }).to eq [:now]
      end

      it "runs and records a module's method that rspec-mocks stubs to call the original, and after" do
        clock = load_module("  def self.now(zone, utc: false, &block) = [:real, zone, utc, block&.call]")
        allow(clock).to receive(:now).and_call_original
        logger.calls.clear

        expect(clock.now("UTC", utc: true) { :block }).to eq [:real, "UTC", true, :block]
        expect(logger.calls.map { |call| call[:called_name] }).to eq [:now]

        SpecFramework.forget_stubs_on(clock)
        expect(clock.now("UTC")).to eq [:real, "UTC", false, nil]
      end

      it "runs a module's method stubbed to call the original with tracing stopped" do
        clock = load_module("  def self.now = :real")
        described_class.stop
        allow(clock).to receive(:now).and_call_original

        expect(clock.now).to eq :real
      end

      it "puts back the module's own method after a stub, when Kernel has a method of the same name" do
        shelf = load_module("  def self.load(name) = [:real, name]")
        allow(shelf).to receive(:load).and_return(:stubbed)
        expect(shelf.load("a")).to eq :stubbed

        SpecFramework.forget_stubs_on(shelf)

        expect(shelf.load("b")).to eq [:real, "b"]
      end

      it "runs a module's method that reads its caller's frame, stubbed to call the original" do
        clock = load_module("  def self.now = caller_locations(1, 1) && :real")
        allow(clock).to receive(:now).and_call_original
        logger.calls.clear

        expect(clock.now).to eq :real
        expect(logger.calls.map { |call| call[:called_name] }).to eq [:now]
      end

      it "runs a module's method of a name def cannot take, stubbed to call the original" do
        clock = load_module("  define_singleton_method('right now') { |zone, &block| [:real, zone, block&.call] }")
        allow(clock).to receive(:"right now").and_call_original
        logger.calls.clear

        expect(clock.public_send("right now", "UTC") { :block }).to eq [:real, "UTC", :block]
        expect(logger.calls.map { |call| call[:called_name] }).to eq [:"right now"]
      end

      it "passes keywords and a block to a method of a name def cannot take, stubbed or not" do
        clock = load_module(<<~RUBY)
          define_singleton_method("right now") { |zone, utc: false, &block| [zone, utc, block&.call] }
        RUBY
        direct = clock.public_send("right now", "UTC", utc: true) { :block }
        allow(clock).to receive(:"right now").and_call_original

        expect([direct, clock.public_send("right now", "UTC", utc: true) { :block }]).to eq [["UTC", true, :block]] * 2
      end

      it "records what a method of a name def cannot take returned, at tier 3" do
        described_class.stop
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism, tier: 3))
        klass, = load_class(%(  define_method("goes well") { |times| "x" * times }))
        klass.new.public_send("goes well", 2)

        expect(logger.returns.map { |row| row[:return_class] }).to eq %w[String]
      end

      it "leaves the removal of a method to the program when the class's own hash raises" do
        klass, = load_class("  def self.hash = raise('no hash')\n  def gone = 1")

        expect { klass.send(:remove_method, :gone) }.not_to raise_error
        expect(klass.method_defined?(:gone)).to be false
      end

      it "drops its wrapper when the wrapped method is undefined" do
        klass, = load_class("  def gone = 1")
        klass.send(:undef_method, :gone)

        expect(klass.new.respond_to?(:gone)).to be false
        expect { klass.new.gone }.to raise_error(NoMethodError, /undefined method/)
      end

      it "drops its wrapper when a wrapped class method is removed, or undefined" do
        klass, = load_class("  def self.gone = 1\n  def self.away = 2")
        klass.singleton_class.remove_method(:gone)
        klass.singleton_class.undef_method(:away)

        expect([klass.respond_to?(:gone), klass.respond_to?(:away)]).to eq [false, false]
        expect { klass.gone }.to raise_error(NoMethodError, /undefined method/)
      end

      it "leaves an alias of the original alone when the method is redefined to call it" do
        klass, = load_class("  def on = 1\n  alias on_before on\n  def on = on_before + 1\n  public :on_before")

        expect(klass.new.on).to eq 2
      end

      it "records a method of a name def cannot take, and the next call after it raised" do
        klass, = load_class(<<~RUBY)
          define_method("goes well") { |times| "x" * times }
          define_method("goes wrong") { raise "boom" }
        RUBY
        object = klass.new

        expect(object.public_send("goes well", 2)).to eq "xx"
        expect { object.public_send("goes wrong") }.to raise_error("boom")
        object.public_send("goes well", 1)

        expect(logger.calls.map { |call| call.values_at(:called_name, :step) })
          .to eq [[:"goes well", 1], [:"goes wrong", 1], [:"goes well", 1]]
      end

      it "records a call made with no frame above it, a thread's own body, with no call site" do
        klass, = load_class("  def work = :done")

        expect(Thread.new(&klass.new.method(:work)).value).to eq :done
        expect(logger.calls.last).to include(called_name: :work, call_file: nil, call_line: nil)
      end

      it "records nothing of what the sink itself calls while it writes a row" do
        klass, = load_class("  def work = :done\n  def note = :noted")
        object = klass.new
        allow(logger).to receive(:log_call).and_wrap_original do |original, **fields|
          object.note
          original.call(**fields)
        end

        expect(object.work).to eq :done
        expect(logger.calls.map { |call| call[:called_name] }).to eq [:work]
      end

      it "records nothing of what a load hook, a debugger's for one, calls while a wrapper is compiled" do
        klass, = load_class("  def note = :noted")
        object = klass.new
        hook = TracePoint.new(:script_compiled) do |compiled|
          object.note if compiled.instruction_sequence.path == "(runtime_analysis wrapper)"
        end

        hook.enable { load_class("  def work = :done") }
        expect(logger.calls).to eq []
      end

      it "hands recording to the new sink when it is started again without a stop" do
        later = SpyLogger.new
        described_class.start(logger: later, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism))
        klass, = load_class("  def work = :done")
        klass.new.work

        expect(logger.calls).to eq []
        expect(later.calls.map { |call| call[:called_name] }).to eq [:work]
      end

      it "wraps and records a class method call" do
        klass, = load_class("  def self.build = :made")
        expect(klass.build).to eq :made

        expect(logger.calls.last).to include(
          called_name: :build, called_class_method: true, called_class: klass.name
        )
      end

      it "reports stats with the running flag, and the native sink's counters where there is one" do
        stats = described_class.stats
        expect(stats[:running]).to be true
        expect(stats).to include(*(Native.loaded? ? %i[dropped streams] : %i[routes]))
      end

      it "answers with the trees its recorder has started, counted by their entry point" do
        klass, = load_class("  def tick = :t")
        described_class.with_entry_point("GET /ticks") { 2.times { klass.new.tick } }

        expect(described_class.seen.to_h).to include("trees" => { "spec" => 0, "run" => 2, "unknown" => 0 },
                                                     "run_entry_points" => { "GET /ticks" => 2 })
      end

      it "counts the routes it has recorded, however often each is taken" do
        klass, = load_class("  def outer = inner\n  def inner = 1")
        object = klass.new
        3.times { object.outer }
        object.inner

        expect(described_class.stats[:routes]).to eq 3
      end

      it "includes the novelty gate's recorded/skipped counts when adaptive is on" do
        described_class.stop
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism, novelty: Novelty.new(resample: 1000)))
        klass, = load_class("  def tick = :t")
        obj = klass.new
        5.times { obj.tick }

        stats = described_class.stats
        expect(stats).to include(:recorded, :skipped)
        expect(stats[:recorded] + stats[:skipped]).to be_positive
      end

      it "records the caller's call site" do
        klass, = load_class("  def ping = :pong")
        obj = klass.new

        line = __LINE__ + 1
        obj.ping
        expect(logger.calls.last).to include(call_file: __FILE__, call_line: line)
      end

      it "reuses the id and refreshes the location when a method is redefined" do
        klass, = load_class("  def val = 1")
        klass.new.val
        redef = File.join(@dir, "redef.rb")
        define_at(klass, "def val = 2", redef, 3)

        expect(klass.new.val).to eq 2
        expect(described_class.registry.files).to eq [redef]
        expect(logger.calls.last).to include(called_name: :val, called_file: redef, called_line: 3)
      end

      it "calls a method redefined with other parameters as it is now, and says nothing of its own on stderr" do
        klass, = load_class("  def val(one) = one\n\n  private\n\n  def hidden(one) = one")
        klass.new.val(1)
        was = $VERBOSE
        $VERBOSE = true

        again = "def val(one, two) = one + two\nprivate def hidden(one, two) = one + two"
        expect { klass.class_eval(again, File.join(@dir, "again.rb"), 1) }.not_to output(/\(runtime_analysis/).to_stderr
        expect([klass.new.val(1, 2), klass.new.send(:hidden, 1, 2)]).to eq [3, 3]
        expect(logger.calls.map { |call| call[:called_name] }).to eq %i[val val hidden]
      ensure
        $VERBOSE = was
      end

      it "never takes a call through an earlier recording's wrapper for one of its own methods" do
        earlier, = load_class("  def early(text) = text")
        described_class.stop
        later = SpyLogger.new
        described_class.start(logger: later, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism, tier: 2))
        fresh, = load_class("  def late = :late")

        expect(earlier.new.early("still works")).to eq "still works"
        fresh.new.late

        expect(later.calls.map { |call| call.values_at(:called_class, :called_name) }).to eq [[fresh.name, :late]]
        expect(logger.calls).to eq []
      end

      it "runs a recorded method and records nothing of it once stopped" do
        klass, = load_class("  def quiet = 1\n  define_method('very quiet') { 2 }")
        described_class.stop

        expect([klass.new.quiet, klass.new.public_send("very quiet")]).to eq [1, 2]
        expect(logger.calls).to be_empty
      end

      it "records nothing once stopped" do
        described_class.stop
        klass, = load_class("  def quiet = 1")
        klass.new.quiet

        expect(logger.calls).to be_empty
      end

      it "preserves private visibility declared after the method definition" do
        klass, = load_class(<<~RUBY)
          def hidden = :secret
          private :hidden
        RUBY
        obj = klass.new

        expect { obj.hidden }.to raise_error(NoMethodError)
        expect(obj.send(:hidden)).to eq :secret
      end

      it "preserves protected visibility declared after the method definition" do
        klass, = load_class(<<~RUBY)
          def touch = :ok
          protected :touch
        RUBY
        obj = klass.new

        expect { obj.touch }.to raise_error(NoMethodError)
        expect(obj.send(:touch)).to eq :ok
      end

      it "preserves a private class method declared after the definition" do
        klass, = load_class(<<~RUBY)
          def self.built = :made
          private_class_method :built
        RUBY

        expect { klass.built }.to raise_error(NoMethodError)
        expect(klass.send(:built)).to eq :made
      end

      it "restores public visibility when a method is re-published" do
        klass, = load_class(<<~RUBY)
          private

          def formerly = :now_public
          public :formerly
        RUBY

        expect(klass.new.formerly).to eq :now_public
      end

      it "still records a call to a method privatized after its definition" do
        klass, = load_class(<<~RUBY)
          def hidden = :secret
          private :hidden
        RUBY
        klass.new.send(:hidden)

        expect(logger.calls.last).to include(called_name: :hidden)
      end

      context "when a call ends without returning or raising" do
        it "leaves the tree when a block's return unwinds through a wrapped method" do
          klass, = load_class(<<~RUBY)
            def fetch = request { |response| return response }
            def request = yield(:response)
            def after = :next_tree
          RUBY
          obj = klass.new

          expect(obj.fetch).to eq :response
          obj.after
          expect(logger.calls.last).to include(called_name: :after, step: 1)
        end

        it "leaves the tree when a throw unwinds through a wrapped method" do
          klass, = load_class(<<~RUBY)
            def bail = throw(:done, :thrown)
            def after = :next_tree
          RUBY
          obj = klass.new

          expect(catch(:done) { obj.bail }).to eq :thrown
          obj.after
          expect(logger.calls.last).to include(called_name: :after, step: 1)
        end
      end

      it "asks a novelty gate of the program's own about every call" do
        gate = Class.new do
          attr_reader :recorded, :skipped

          def initialize = @recorded = @skipped = 0

          def record?(_path)
            (@recorded + @skipped).even? ? (@recorded += 1) : (@skipped += 1) && false
          end
        end.new
        described_class.stop
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism, novelty: gate))
        klass, = load_class("  def tick = :t")
        object = klass.new
        6.times { object.tick }

        expect(logger.calls.size).to eq 3
        expect(described_class.stats).to include(recorded: 3, skipped: 3)
      end

      it "stops recording a repeated path when a novelty gate is set" do
        described_class.stop
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism, novelty: Novelty.new(resample: 1000)))
        klass, = load_class("  def tick = :t")
        obj = klass.new

        20.times { obj.tick }
        expect(logger.calls.size).to be_between(1, 2)
      end

      it "captures argument classes end to end at tier 2" do
        described_class.stop
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism, tier: 2))
        klass, = load_class("  def greet(name) = name")
        klass.new.greet("Sam")

        expect(logger.calls.last[:arg_classes]).to eq %w[String]
      end

      it "records what a method of a name def cannot take was called on and with, at tier 2" do
        described_class.stop
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism, tier: 2))
        klass, = load_class(%(  define_method("goes well") { |times, pad: ""| pad + ("x" * times) }))
        klass.new.public_send("goes well", 2, pad: "-")

        expect(logger.calls.last).to include(called_class: klass.name, arg_classes: %w[Integer])
        expect(logger.kwargs.map { |row| row[:kwarg_classes] }).to eq [{ pad: "String" }]
      end

      it "records what a stubbed method was called with when the stub calls the original, at tier 2" do
        described_class.stop
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism, tier: 2))
        clock = load_module("  def self.now(zone, utc: false) = [zone, utc]")
        allow(clock).to receive(:now).and_call_original
        logger.calls.clear
        clock.now("UTC", utc: true)

        expect(logger.calls.map { |call| call[:arg_classes] }).to eq [%w[String]]
        expect(logger.kwargs.map { |row| row[:kwarg_classes] }).to eq [{ utc: "TrueClass" }]
      end

      context "when keywords are passed to a method" do
        before do
          described_class.stop
          described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                                capture: Capture.new(tier: 2, mechanism: mechanism))
        end

        it "records them as the Hash the method receives, when it has no keyword parameters" do
          klass, = load_class("  def create(params) = params\n  def update(id, params = {}) = params")
          klass.new.create(name: "Kana")
          klass.new.update(7, name: "Kanji")

          expect(logger.calls.map { |call| call[:arg_classes] }).to eq [%w[Hash], %w[Integer Hash]]
          expect(logger.kwargs).to eq []
        end

        it "records them as keywords when the method takes keywords" do
          klass, = load_class("  def create(name:) = name\n  def update(id, **changes) = changes")
          klass.new.create(name: "Kana")
          klass.new.update(7, name: "Kanji")

          expect(logger.calls.map { |call| call[:arg_classes] }).to eq [[], %w[Integer]]
          expect(logger.kwargs.map { |row| row[:kwarg_classes] }).to eq [{ name: "String" }, { name: "String" }]
        end
      end

      it "follows a change of visibility made after the class has closed" do
        skip "a change by name is heard through the extension's C lookups" unless Native.loaded?

        klass, = load_class("  def self.build = new\n\n  private\n\n  def hidden = 1")
        klass.send(:public, :hidden)
        opened = klass.new.hidden
        klass.send(:private, :hidden)
        klass.private_class_method :build

        expect(opened).to eq 1
        expect { klass.new.hidden }.to raise_error(NoMethodError, /private method/)
        expect { klass.build }.to raise_error(NoMethodError, /private method/)

        klass.public_class_method :build
        klass.send(:protected, :hidden)

        expect(klass.build).to be_a(klass)
        expect(klass.protected_instance_methods(false)).to include(:hidden)
        expect { klass.public(:hidden) }.to raise_error(NoMethodError, /private method [`']public'/)
      end

      it "follows a change of visibility on a class whose own hash raises" do
        skip "a change by name is heard through the extension's C lookups" unless Native.loaded?

        klass, = load_class("  def self.hash = raise('no hash')\n  def hidden = 1")

        expect { klass.send(:private, :hidden) }.not_to raise_error
        expect(klass.private_method_defined?(:hidden)).to be true
      end

      it "leaves a method defined with define_method under private as private" do
        path = File.join(@dir, "hidden.rb")
        File.write(path, <<~RUBY)
          class HiddenFixture
            def shown = 1

            private

            define_method(:hidden) { 2 }
            define_method(:copied, instance_method(:shown))
          end
        RUBY
        load path

        expect(HiddenFixture.private_instance_methods(false)).to include(:hidden, :copied)
        expect(HiddenFixture.new.send(:copied)).to eq 1
      ensure
        Object.send(:remove_const, :HiddenFixture) if Object.const_defined?(:HiddenFixture)
      end

      it "leaves a method defined with define_method under protected as protected" do
        path = File.join(@dir, "guarded.rb")
        File.write(path, <<~RUBY)
          class GuardedFixture
            def shown = 1
            def reach(other) = other.guarded

            protected

            define_method(:guarded) { 2 }
            define_method(:copied, instance_method(:shown))
          end
        RUBY
        load path

        expect(GuardedFixture.protected_instance_methods(false)).to include(:guarded, :copied)
        expect(GuardedFixture.new.reach(GuardedFixture.new)).to eq 2
        expect { GuardedFixture.new.guarded }.to raise_error(NoMethodError, /protected method/)
      ensure
        Object.send(:remove_const, :GuardedFixture) if Object.const_defined?(:GuardedFixture)
      end

      it "leaves a module_function method defined with define_method callable on the module" do
        skip "JRuby's module_function leaves a define_method's method out of the private ones" if RUBY_ENGINE == "jruby"

        path = File.join(@dir, "functions.rb")
        File.write(path, <<~RUBY)
          module FunctionsFixture
            module_function

            define_method(:twice) { |number| number * 2 }
          end
        RUBY
        load path

        expect(FunctionsFixture.twice(2)).to eq 4
        expect(FunctionsFixture.private_instance_methods(false)).to eq [:twice]
      ensure
        Object.send(:remove_const, :FunctionsFixture) if Object.const_defined?(:FunctionsFixture)
      end

      it "follows an Array return's elements to the messages later sent to them at tier 3" do
        described_class.stop
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism, tier: 3))
        klass, = load_class("  def books = [self, Object.new]\n  def title = :t")
        obj = klass.new
        obj.books.first.title

        count, elements = logger.returns.first[:elements]
        expect(count).to eq 2
        expect(elements.first).to eq [klass.name, obj.object_id]
        expect(logger.calls.last).to include(called_name: :title, receiver_id: obj.object_id)
      end

      it "lets through a timeout that arrived while a return row was written, and starts the next tree afresh" do
        described_class.stop
        described_class.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                              capture: Capture.new(mechanism: mechanism, tier: 3))
        klass, = load_class("  def work = :done")
        object = klass.new
        writing = Queue.new
        timed_out = Queue.new
        logger.define_singleton_method(:log_return) do |**|
          writing << true
          timed_out.pop
        end
        thread = Thread.new do
          object.work
        rescue Errors.timed_out => e
          object.work
          e.message
        end
        writing.pop
        thread.raise(Errors.timed_out, "from outside")
        2.times { timed_out << true }

        expect(thread.value).to eq "from outside"
        expect(logger.calls.map { |call| call[:step] }).to eq [1, 1]
      end

      describe "entry-point identity" do
        after { described_class.entry_point = nil }

        it "reads back the entry point the host sets" do
          described_class.entry_point = "spec/foo_spec.rb:7"
          expect(described_class.entry_point).to eq "spec/foo_spec.rb:7"
        end

        it "scopes an entry point to a block and restores the previous value, even on a raise" do
          described_class.entry_point = "outer"
          expect { described_class.with_entry_point("inner") { raise "boom" } }.to raise_error("boom")
          expect(described_class.entry_point).to eq "outer"
        end

        it "stamps the entry point on a traced call tree end to end" do
          klass, = load_class("  def work = :done")
          obj = klass.new

          described_class.with_entry_point("spec/foo_spec.rb:7") { obj.work }

          expect(logger.entries.last).to include(entry_point: "spec/foo_spec.rb:7")
          expect(logger.entries.last[:stack_uuid]).to eq logger.calls.last[:stack_uuid]
        end
      end

      it "handles a method defined inside a traced call without recursing" do
        klass, = load_class(<<~RUBY)
          def grow
            self.class.class_eval("def sprout = :leaf")
            :grown
          end
        RUBY
        obj = klass.new

        expect(obj.grow).to eq :grown
        expect(obj.sprout).to eq :leaf
      end
    end

    RSpec.describe Trace, mutant_expression: TRACED do
      context "in a process that has not started recording" do
        let(:left_behind) { %i[@installer @recorder @registry @visibility_sync @enabled] }

        def never_started
          kept = left_behind.to_h { |name| [name, described_class.instance_variable_get(name)] }
          left_behind.each { |name| described_class.instance_variable_set(name, nil) }
          yield
        ensure
          kept.each { |name, value| described_class.instance_variable_set(name, value) }
        end

        before { described_class.stop }

        it "has nothing to stop" do
          expect(never_started { [described_class.stop, described_class.enabled?] }).to eq [nil, false]
        end

        it "records on a Ruby that cannot be told when a class body ends, as TruffleRuby cannot", :extension do
          stub_const("TracePoint", Class.new { def self.new(*) = raise(ArgumentError, "unknown event: end") })
          logger = SpyLogger.new
          name = "TraceFixture#{SecureRandom.hex(6)}"

          Dir.mktmpdir do |dir|
            path = File.join(File.realpath(dir), "#{name.downcase}.rb")
            File.write(path, "class #{name}\n  def ping = :pong\nend\n")
            never_started do
              described_class.start(logger: logger, inclusion: Inclusion.new(included: [File.dirname(path)]))
              load path
              Object.const_get(name).new.ping
              described_class.stop
            end
          end

          expect(logger.calls.last).to include(called_name: :ping)
        end

        it "asks Ruby to tell it of class bodies ending and of no other event", :extension do
          asked = []
          quiet = double(enable: nil, disable: nil)
          stub_const("TracePoint", Class.new do
            define_singleton_method(:new) { |*events| asked << events and quiet }
          end)

          never_started do
            described_class.start(logger: SpyLogger.new, inclusion: Inclusion.new(included: []))
            described_class.stop
          end

          expect(asked).to eq [[:end]]
        end

        it "has no gems to sweep, and none of its wrappers anywhere" do
          expect(never_started { [described_class.sweep, described_class.wraps?(Module.new)] }).to eq [nil, false]
        end

        it "runs a request, with no hold to keep it in, to tell of a report or to ask about a nil" do
          asked = never_started do
            described_class.request("GET /a") do
              [described_class.keep_request, described_class.reported(false), described_class.nil_origin(nil)]
            end
          end

          expect(asked).to eq [nil, nil, nil]
        end

        it "has no discovery to pause or resume around a reload" do
          expect(never_started { [described_class.pause_discovery, described_class.resume_discovery] }).to eq [nil, nil]
        end

        it "reports that it is not running, with no routes to count" do
          stats = never_started { described_class.stats }

          expect(stats).to include(running: false)
          expect(stats).not_to include(:routes)
        end
      end
      context "naming a request" do
        after { described_class.entry_point = nil }

        def named(*identity) = described_class.request(*identity) { described_class.entry_point }

        it "names the request's trees for as long as it runs" do
          expect([named("GET /x"), described_class.entry_point]).to eq ["GET /x", nil]
        end

        it "names nothing for a request that has no name" do
          expect(named).to be_nil
        end

        it "leaves the name something outside gave the trees, during the request and after it" do
          described_class.entry_point = "spec/x_spec.rb:3"

          expect([named("GET /x"), named, described_class.entry_point]).to eq ["spec/x_spec.rb:3"] * 3
        end
      end

      context "started a second time under -w", :extension do
        let(:nowhere) { Inclusion.new(included: []) }

        after { described_class.stop }

        it "redefines nothing of what the first start put in place" do
          start = -> { described_class.start(logger: SpyLogger.new, inclusion: nowhere) }
          start.call

          expect { with_warnings(&start) }.not_to output.to_stderr
        end

        def with_warnings
          verbose = $VERBOSE
          $VERBOSE = true
          yield
        ensure
          $VERBOSE = verbose
        end
      end

      context "without the extension" do
        let(:nowhere) { Inclusion.new(included: []) }

        before { allow(Native).to receive(:loaded?).and_return(false) }
        after { described_class.stop }

        it "reports no counters of a sink it has not got" do
          expect(described_class.stats).not_to include(:dropped, :streams)
        end

        it "does not start with wrappers that are made of it" do
          expect do
            described_class.start(logger: SpyLogger.new, inclusion: nowhere, capture: Capture.new(mechanism: :native))
          end
            .to raise_error(LoadError, Native.missing)
        end

        it "starts with the wrapper written in Ruby alone" do
          expect do
            described_class.start(logger: SpyLogger.new, inclusion: nowhere, capture: Capture.new(mechanism: :pure))
          end
            .not_to raise_error
        end
      end

      describe ".configuration" do
        it "makes the settings a recording starts from, new each time it is asked" do
          first = described_class.configuration

          expect(first).to be_an_instance_of Configuration
          expect(described_class.configuration).not_to be first
        end
      end

      describe ".raised_since" do
        it "gives the exception being raised, unless it is the one that was already being handled" do
          raise "boom"
        rescue RuntimeError => e
          expect(described_class.raised_since(nil)).to be e
          expect(described_class.raised_since(e)).to be_nil
        end
      end

      describe ".start_configured" do
        let(:configuration) { Configuration.new }
        let(:logger) { SpyLogger.new }
        let(:started) { {} }

        before do
          allow(described_class).to receive(:start) { |**options| started.merge!(options) }
          allow(described_class).to receive(:sweep)
        end

        def capture
          described_class.start_configured(configuration, logger)
          started.fetch(:capture)
        end

        it "starts writing to the logger for what the configuration includes, then looks for methods already defined" do
          inclusion = Inclusion.new(included: [__dir__])
          allow(configuration).to receive(:inclusion).and_return(inclusion)
          described_class.start_configured(configuration, logger)

          expect(started).to include(logger: logger, inclusion: inclusion, called: nil)
          expect(described_class).to have_received(:start).ordered
          expect(described_class).to have_received(:sweep).ordered
        end

        it "captures at the tier, by the mechanism and for the class builders the configuration names" do
          configuration.tier = :raises
          configuration.mechanism = :pure

          expect(capture.to_h.except(:seen)).to match(tier: 4, mechanism: :pure, builders: configuration.class_builders,
                                                      novelty: nil, hold: nil, probe: nil, ivars: false)
        end

        it "counts the trees the run starts, for the manifest of the configuration's recording" do
          allow(Recording).to receive(:seen).with(configuration).and_return(:counted_for_the_manifest)

          expect(capture.seen).to eq :counted_for_the_manifest
        end

        it "probes the methods the configuration names" do
          configuration.probe = ["Shop#price"]

          expect(capture.probe).to eq(["Shop#price"])
        end

        it "asks for the ivars each method writes only when record_ivars is on" do
          configuration.record_ivars = true

          expect(capture.ivars).to be true
        end

        it "skips the calls a recording repeats when the configuration is adaptive" do
          configuration.adaptive = true

          expect(capture.novelty).to be_an_instance_of Novelty
        end

        it "loads no nil index for a recording that keeps every request" do
          allow(NilOrigin).to receive(:configure)
          capture

          expect(NilOrigin).not_to have_received(:configure)
        end

        context "with a gem included" do
          before do
            configuration.include_gems "rspec-core"
            allow(Installer).to receive(:called_names).and_return(Set[:describe])
          end

          it "starts with the names called in the directories the app's own code is in" do
            described_class.start_configured(configuration, logger)

            expect(started).to include(called: Set[:describe])
            expect(Installer).to have_received(:called_names).with(%w[app lib].map { |name| File.expand_path(name) })
          end
        end

        context "with errors-only recording asked for" do
          before { configuration.errors_only = true }
          after { NilOrigin.index = nil }

          it "holds each request until the signal the configuration names says it failed" do
            configuration.error_signal = :tracker
            allow(Hold).to receive(:new).and_call_original

            expect(capture.hold).to be_an_instance_of Hold
            expect(Hold).to have_received(:new).with(logger: logger, signal: :tracker, warn_untold: true)
          end

          it "loads the index the configuration names, to say where a failed request's nil came from" do
            configuration.nil_index = "config/shop_nils.json"
            capture

            expect(NilOrigin.index.status).to include("shop_nils.json")
          end

          it "holds requests all the same when the index cannot be loaded" do
            allow(NilOrigin).to receive(:configure).and_raise(Errors.not_permitted)
            Failsafe.strict = false

            expect { expect(capture.hold).to be_an_instance_of Hold }.to output(/Errno::EACCES/).to_stderr
          ensure
            Failsafe.strict = true
            Failsafe.reset
          end
        end
      end

      context "with the C wrapper", :extension do
        let(:mechanism) { :native }

        include_examples "tracing through a wrapper"
      end

      context "with a wrapper written in Ruby", :extension do
        let(:mechanism) { :ruby }

        include_examples "tracing through a wrapper"
      end

      context "with the pure wrapper" do
        let(:mechanism) { :pure }

        include_examples "tracing through a wrapper", sweeps: true
      end
    end
  end
end
