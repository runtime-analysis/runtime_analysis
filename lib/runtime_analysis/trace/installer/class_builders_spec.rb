# frozen_string_literal: true

require "runtime_analysis/trace"
require "tmpdir"
require "securerandom"

require "rspec/support/source"
require "rspec/support/source/node"

module RuntimeAnalysis
  module Trace
    class Installer
      RSpec.describe ClassBuilders, :extension,
                     mutant_expression: %w[RuntimeAnalysis::Trace::Installer*
                                           RuntimeAnalysis::Trace::Installer::Wrapping*] do
        let(:logger) do
          Class.new do
            def frames = (@frames ||= [])
            def log_call(path:, **) = frames << path.frame
          end.new
        end
        let(:app) { File.join(@dir, "app") }
        let(:elsewhere) { File.join(@dir, "vendor") }
        let(:suffix) { SecureRandom.hex(6) }
        let(:builders) { described_class.default }

        around do |example|
          Dir.mktmpdir do |dir|
            @dir = dir
            example.run
          end
        end

        before do
          Trace.start(logger: logger, inclusion: Inclusion.new(included: [app]),
                      capture: Capture.new(builders: builders))
        end
        after { Trace.stop }

        def load_into(directory, source)
          path = File.join(directory, "#{SecureRandom.hex(6)}.rb")
          FileUtils.mkdir_p(directory)
          File.write(path, source)
          load path
          path
        end

        def constant(name) = Object.const_get("#{name}#{suffix}")

        def recorded
          logger.frames.map { |klass, name, *| "#{klass.delete_suffix(suffix)}##{name}" }
        end

        it "records a read of a field of a Data class the app defines" do
          load_into(app, "Point#{suffix} = Data.define(:x, :y)\n")
          point = constant("Point").new(x: 1, y: 2)

          expect(point.x).to eq 1
          expect(recorded).to eq ["Point#x"]
        end

        it "records a field the app named with a String as it does one named with a Symbol" do
          load_into(app, "Point#{suffix} = Data.define('x', :y)\n")
          point = constant("Point").new(x: 1, y: 2)

          expect([point.x, point.y]).to eq [1, 2]
          expect(logger.frames.map { |_, name, *| name }).to eq %i[x y]
        end

        it "places the field on the line that defined the class" do
          path = load_into(app, "# a value\nPoint#{suffix} = Data.define(:x)\n")
          constant("Point").new(x: 1).x

          expect(logger.frames.first[2..3]).to eq [path, 2]
        end

        it "places the field on the line that called the builder, whatever line of the app called that" do
          path = load_into(app, "make = -> { Data.define(:x) }\n\nPoint#{suffix} = make.call\n")
          constant("Point").new(x: 1).x

          expect(logger.frames.first[2..3]).to eq [path, 1]
        end

        it "names the field by the class that inherits from what was built" do
          load_into(app, "class Point#{suffix} < Data.define(:x)\nend\n")
          constant("Point").new(x: 1).x

          expect(recorded).to eq ["Point#x"]
        end

        it "records a Struct's readers and writers" do
          load_into(app, "Point#{suffix} = Struct.new(:x, keyword_init: true)\n")
          point = constant("Point").new(x: 1)
          point.x = point.x + 1

          expect(point.to_h).to eq(x: 2)
          expect(recorded).to eq ["Point#x", "Point#x="]
        end

        it "hands the builder the keywords it was called with" do
          load_into(app, "Point#{suffix} = Struct.new(:x, keyword_init: true)\n")

          expect(constant("Point").keyword_init?).to be true
        end

        it "gives a builder no method of another's, so Data still has no new" do
          expect(Data).not_to respond_to(:new)
        end

        it "records nothing else the builder put on the class" do
          load_into(app, "Point#{suffix} = Data.define(:x)\n")
          point = constant("Point").new(x: 1)
          point.to_h
          point.inspect

          expect(recorded).to eq []
        end

        it "still records a method the app writes in the builder's block, where it is written" do
          path = load_into(app, "Point#{suffix} = Data.define(:x) do\n  def double = x * 2\nend\n")

          expect(constant("Point").new(x: 2).double).to eq 4
          expect(logger.frames.map { |frame| frame[1..3] }).to eq [[:double, path, 2], [:x, path, 1]]
        end

        it "leaves a class built outside the app's code alone" do
          load_into(elsewhere, "Point#{suffix} = Data.define(:x)\n")
          constant("Point").new(x: 1).x

          expect(recorded).to eq []
        end

        it "leaves a class a gem built for itself alone, though the gem is included and the app reads its field" do
          Trace.stop
          Trace.start(logger: logger, inclusion: Inclusion.new(included: [app], gems: { elsewhere => 1 }),
                      called: Set[:x], capture: Capture.new(builders: builders))
          load_into(elsewhere, "Point#{suffix} = Data.define(:x)\n")
          load_into(app, "class Reader#{suffix}\n  def read = Point#{suffix}.new(x: 1).x\nend\n")

          expect(constant("Reader").new.read).to eq 1
          expect(recorded).to eq ["Reader#read"]
        end

        it "leaves a class alone when no line of the program asked for it, as in a thread whose body is the builder" do
          point = Thread.new(:x, &Data.method(:define)).value

          expect(point.new(x: 1).x).to eq 1
          expect(recorded).to eq []
        end

        it "builds the class as usual once recording has stopped" do
          Trace.stop
          load_into(app, "Point#{suffix} = Data.define(:x)\n")

          expect(constant("Point").new(x: 1).x).to eq 1
          expect(recorded).to eq []
          expect(constant("Point").ancestors.none? { |mod| Trace.wraps?(mod) }).to be true
        end

        it "leaves a class alone when recording was started without its builder" do
          Trace.stop
          Trace.start(logger: logger, inclusion: Inclusion.new(included: [app]))
          load_into(app, "Point#{suffix} = Data.define(:x)\n")
          constant("Point").new(x: 1).x

          expect(recorded).to eq []
        end

        it "wraps the fields of a class built during a reload once the reload is over" do
          Trace.pause_discovery
          load_into(app, "Point#{suffix} = Data.define(:x)\n")
          Trace.resume_discovery
          constant("Point").new(x: 1).x

          expect(recorded).to eq ["Point#x"]
        end

        context "with a builder of the app's choosing" do
          let(:builders) do
            load_into(elsewhere, <<~RUBY)
              class Record#{suffix}
                def self.of(*fields) = Class.new { attr_reader(*fields) }
              end
            RUBY
            [[constant("Record"), :of]]
          end

          it "records the fields of a class it builds for the app" do
            load_into(app, "Point#{suffix} = Record#{suffix}.of(:x, :y)\n")
            constant("Point").new.y

            expect(recorded).to eq ["Point#y"]
          end

          it "takes for fields only the names among what the builder was given" do
            load_into(elsewhere, <<~RUBY)
              class Sized#{suffix}
                def self.of(_size, *fields) = Class.new { attr_reader(*fields) }
              end
            RUBY
            Trace.stop
            Trace.start(logger: logger, inclusion: Inclusion.new(included: [app]),
                        capture: Capture.new(builders: [[constant("Sized"), :of]]))
            load_into(app, "Point#{suffix} = Sized#{suffix}.of(2, :x)\n")
            constant("Point").new.x

            expect(recorded).to eq ["Point#x"]
          end

          it "takes what the builder made for no class when it is not one, whatever it answers when asked" do
            load_into(elsewhere, <<~RUBY)
              class Loose#{suffix}
                def method_defined?(*) = true
                def self.of(*) = new
              end
            RUBY
            Trace.stop
            Trace.start(logger: logger, inclusion: Inclusion.new(included: [app]),
                        capture: Capture.new(builders: [[constant("Loose"), :of]]))

            expect { load_into(app, "Made#{suffix} = Loose#{suffix}.of(:x)\n") }.not_to raise_error
            expect(constant("Made")).to be_a(constant("Loose"))
          end

          it "places the fields in the app when the builder's gem is included too" do
            Trace.stop
            Trace.start(logger: logger, inclusion: Inclusion.new(included: [app], gems: { elsewhere => 1 }),
                        called: Set[:x], capture: Capture.new(builders: builders))
            path = load_into(app, "Point#{suffix} = Record#{suffix}.of(:x)\n")
            constant("Point").new.x

            expect(logger.frames.map { |frame| frame[1..3] }).to eq [[:x, path, 1]]
          end

          it "hands the app a class whose own method_defined? raises, and leaves it alone" do
            load_into(elsewhere, <<~RUBY)
              class Hostile#{suffix}
                def self.of(*fields) = Class.new { attr_reader(*fields) }.tap { |built| built.extend(Unasked) }

                module Unasked
                  def method_defined?(*) = raise("not telling")
                end
              end
            RUBY
            Trace.stop
            Trace.start(logger: logger, inclusion: Inclusion.new(included: [app]),
                        capture: Capture.new(builders: [[constant("Hostile"), :of]]))
            load_into(app, "Point#{suffix} = Hostile#{suffix}.of(:x)\n")

            expect(constant("Point").new.x).to be_nil
            expect(recorded).to eq []
          end

          it "hands the app a class whose own hash raises, and leaves it alone" do
            load_into(elsewhere, <<~RUBY)
              class Unkeyed#{suffix}
                def self.of(*fields) = Class.new { attr_reader(*fields) }.tap { |built| built.extend(Unhashed) }

                module Unhashed
                  def hash = raise("no hash")
                end
              end
            RUBY
            Trace.stop
            Trace.start(logger: logger, inclusion: Inclusion.new(included: [app]),
                        capture: Capture.new(builders: [[constant("Unkeyed"), :of]]))
            load_into(app, "Point#{suffix} = Unkeyed#{suffix}.of(:x)\n")

            expect(constant("Point").new.x).to be_nil
            expect(recorded).to eq []
          end

          it "watches a builder once however often recording starts" do
            Trace.stop
            Trace.start(logger: logger, inclusion: Inclusion.new(included: [app]),
                        capture: Capture.new(builders: builders))

            expect(constant("Record").singleton_class.ancestors.count { |mod| described_class.watcher?(mod) }).to eq 1
          end
        end
      end
    end
  end
end
