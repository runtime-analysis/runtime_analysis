# frozen_string_literal: true

require "runtime_analysis/trace"
require "sorbet-runtime"
require "tmpdir"
require "securerandom"

module RuntimeAnalysis
  module Trace
    class Installer
      RSpec.describe "recording a class with Sorbet sigs", :extension,
                     mutant_expression: %w[RuntimeAnalysis::Trace::Installer*
                                           RuntimeAnalysis::Trace::Installer::Wrapping*] do
        let(:logger) do
          Class.new do
            def frames = (@frames ||= [])
            def kwargs = (@kwargs ||= [])
            def log_call(path:, **) = frames << path.frame
            def log_kwargs(**fields) = kwargs << fields
          end.new
        end
        let(:suffix) { SecureRandom.hex(6) }

        around do |example|
          Dir.mktmpdir do |dir|
            @dir = dir
            example.run
          end
        end

        before do
          Trace.start(logger: logger, inclusion: Inclusion.new(included: [@dir]), capture: Capture.new(tier: 2))
        end
        after { Trace.stop }

        def signed
          path = File.join(@dir, "signed.rb")
          File.write(path, <<~RUBY)
            class Signed#{suffix}
              extend T::Sig

              sig { params(name: String).returns(String) }
              def greet(name) = "hi \#{name}"

              def plain = 1

              sig { params(by: Integer).returns(Integer) }
              def self.count(by: 1) = 3 * by

              class << self
                extend T::Sig

                sig { returns(Symbol) }
                def kind = :signed
              end

              private

              sig { returns(Integer) }
              def secret = 1

              def self.bare = 2
            end
          RUBY
          load path
          [Object.const_get("Signed#{suffix}"), path]
        end

        def recorded
          logger.frames.map { |_klass, name, _file, line, class_method| [name, line, class_method] }
        end

        it "records a method with a sig, where the method is written" do
          klass, path = signed
          klass.new.greet("Sam")
          klass.new.plain

          expect(recorded).to eq [[:greet, 5, false], [:plain, 7, false]]
          expect(logger.frames.map { |frame| frame[2] }.uniq).to eq [path]
        end

        it "records it on every call, after sorbet has put its checked method in place" do
          klass, = signed
          object = klass.new
          3.times { object.greet("Sam") }

          expect(recorded.size).to eq 3
        end

        it "records a class method with a sig, written with self or inside class << self" do
          klass, = signed
          klass.count(by: 2)
          klass.kind

          expect(recorded).to eq [[:count, 10, true], [:kind, 16, true]]
          expect(logger.kwargs.map { |row| row[:kwarg_classes] }).to eq [{ by: "Integer" }]
        end

        it "stands nothing in front of a class defined once recording has stopped, and leaves its sigs checked" do
          Trace.stop
          klass, = signed

          expect(klass.new.greet("Sam")).to eq "hi Sam"
          expect { klass.new.greet(3) }.to raise_error(TypeError, /Expected type String/)
          expect(klass.ancestors.first).to be klass
          expect(recorded).to eq []
        end

        context "with a sorbet-runtime that names the method second" do
          let(:klass) do
            Trace.stop
            signed.first.tap do
              Trace.start(logger: logger, inclusion: Inclusion.new(included: [@dir]), capture: Capture.new(tier: 2))
            end
          end

          it "records an instance method it is told of" do
            Sorbet.defined([klass, :plain], { is_singleton_method: false })
            klass.new.plain

            expect(recorded).to eq [[:plain, 7, false]]
          end

          it "records a class method it is told of" do
            Sorbet.defined([klass, :bare], { is_singleton_method: true })
            klass.bare

            expect(recorded).to eq [[:bare, 24, true]]
          end
        end

        it "starts in a program that has not loaded sorbet-runtime" do
          hide_const("T::Private::Methods")

          expect { Sorbet.install }.not_to raise_error
        end

        it "leaves alone a sorbet-runtime that has no such hook to stand in front of" do
          hookless = stub_const("T::Private::Methods", Module.new)
          Sorbet.install

          expect(hookless.singleton_class.ancestors).not_to include(Sorbet)
        end

        it "stands in front of sorbet's hook once, however often recording starts" do
          Trace.stop
          Trace.start(logger: logger, inclusion: Inclusion.new(included: [@dir]), capture: Capture.new(tier: 2))

          expect(T::Private::Methods.singleton_class.ancestors.count(Sorbet)).to eq 1
        end

        it "leaves the sig checked" do
          klass, = signed

          expect { klass.new.greet(3) }.to raise_error(TypeError, /Expected type String/)
        end

        it "leaves a private method private, before it is called and after" do
          klass, = signed
          object = klass.new
          before = klass.private_method_defined?(:secret)
          object.send(:secret)

          expect([before, klass.private_method_defined?(:secret)]).to eq [true, true]
          expect { object.secret }.to raise_error(NoMethodError)
          expect(recorded).to eq [[:secret, 22, false]]
        end
      end
    end
  end
end
