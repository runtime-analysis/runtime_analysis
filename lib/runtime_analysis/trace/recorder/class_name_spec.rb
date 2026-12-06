# frozen_string_literal: true

require "runtime_analysis/trace/recorder/class_name"

module RuntimeAnalysis
  module Trace
    class Recorder
      RSpec.describe ClassName do
        it "names the class of an ordinary receiver" do
          expect(described_class.of("a string")).to eq "String"
        end

        it "names a module receiver directly (the class-method case, where self is the class)" do
          expect(described_class.of(String)).to eq "String"
        end

        it "names a value by its class, and a class or module passed as a value as itself" do
          expect(described_class.of_value("a string")).to eq "String"
          expect(described_class.of_value(String)).to eq "#<Class:String>"
          expect(described_class.of_value(Comparable)).to eq "#<Class:Comparable>"
          expect(described_class.of_value(Class.new(StandardError))).to eq "#<Class:StandardError(anonymous)>"
        end

        it "attributes an anonymous class to its nearest named ancestor" do
          anon = Class.new(StandardError)
          expect(described_class.of(anon.new)).to eq "StandardError(anonymous)"
        end

        it "names an anonymous class after the module it includes when its superclass is Object" do
          stub_const("TraceConcernFixture", Module.new)
          anon = Class.new { include TraceConcernFixture }

          expect(described_class.of(anon.new)).to eq "TraceConcernFixture(anonymous)"
        end

        it "prefers a named superclass to an included module" do
          stub_const("TraceConcernFixture", Module.new)
          anon = Class.new(StandardError) { include TraceConcernFixture }

          expect(described_class.of(anon.new)).to eq "StandardError(anonymous)"
        end

        it "never names an anonymous class after one of the recorder's own modules" do
          own = described_class
          stub_const("TraceConcernFixture", Module.new)
          beside_an_app_module = Class.new do
            include TraceConcernFixture
            include own
          end
          alone = Class.new { include own }

          expect([described_class.of(beside_an_app_module.new), described_class.of(alone.new)])
            .to eq ["TraceConcernFixture(anonymous)", "(anonymous)"]
        end

        it "names an anonymous class after a module whose name only begins like the recorder's" do
          stub_const("RuntimeAnalysisFixture", Module.new)

          expect(described_class.of(Class.new { include RuntimeAnalysisFixture }.new))
            .to eq "RuntimeAnalysisFixture(anonymous)"
        end

        it "names an anonymous class after nothing when it has only Object, Kernel and BasicObject above it" do
          expect([described_class.of(Class.new.new), described_class.of(Class.new(BasicObject))])
            .to eq ["(anonymous)", "(anonymous)"]
        end

        it "calls a module with no name, which has no ancestor to be named after, anonymous" do
          expect(described_class.of(Module.new)).to eq "(anonymous)"
          expect(described_class.of_value(Module.new)).to eq "#<Class:(anonymous)>"
        end

        it "names and identifies a proxy that forwards every message, without sending it one" do
          proxy = Class.new(BasicObject) do
            define_method(:method_missing) { |*| ::Kernel.raise("the recorder sent the proxy a message") }
          end
          stub_const("TraceProxyFixture", proxy)

          expect(described_class.of(proxy.new)).to eq "TraceProxyFixture"
          expect(described_class.id_of(proxy.new)).to be_an(Integer)
        end

        it "names an anonymous class after an ancestor's real name, whatever the ancestor prints as" do
          stub_const("TraceLoudFixture", Class.new { def self.to_s = "LOUD" })

          expect(described_class.of(Class.new(TraceLoudFixture).new)).to eq "TraceLoudFixture(anonymous)"
        end

        it "identifies an object as Ruby does" do
          object = Object.new

          expect(described_class.id_of(object)).to eq object.object_id
        end

        it "gives the class of a value, and a class or module passed as a value as itself" do
          expect([described_class.class_of("a string"), described_class.class_of(Comparable)])
            .to eq [String, Comparable]
        end

        it "uses a class's real name when the class overrides name" do
          klass = Class.new(StandardError) { def self.name = "Pretend" }
          expect(described_class.of(klass.new)).to eq "StandardError(anonymous)"
        end

        it "never returns nil for an anonymous receiver" do
          expect(described_class.of(Class.new.new)).to match(/\(anonymous\)\z/)
        end
      end
    end
  end
end
