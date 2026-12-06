# frozen_string_literal: true

require "runtime_analysis/native"
require "open3"

module RuntimeAnalysis
  module Native
    RSpec.describe Native do
      it "is loaded, since nothing is recorded without it" do
        expect(described_class).to be_loaded
        expect { described_class.require! }.not_to raise_error
      end

      describe "the build a program is recorded with", :extension do
        def in_a_ruby_that_loads_it(script)
          Open3.capture2(RbConfig.ruby, "-I", Platform.lib, "-r", "runtime_analysis/native", "-e", script)
        end

        it "has nothing for a spec to steer it by" do
          said, = in_a_ruby_that_loads_it(<<~RUBY)
            native = RuntimeAnalysis::Native
            print({ loaded: native.loaded?, testing: native.const_defined?(:Testing), modules: native.constants.grep(/\\A[A-Z][a-z]/).sort })
          RUBY

          modules = %i[Build ByteSize CallSiteLogger Missing RotationPolicy Sink Wrapper]
          expect(said).to eq({ loaded: true, testing: false, modules: modules }.to_s)
        end
      end

      it "has what the specs steer the extension by in the build they run on", :extension do
        expect(Testing.methods(false)).to include(:refuse, :hold_lock, :fast_path=)
      end

      describe "what it answers for the extension", :extension do
        let(:loggers) { described_class.logger(recording_dir: "/tmp/ra").class }

        it "hands over the entry points the wrappers call" do
          expect(described_class.wrapper).to respond_to(:start, :stop, :register, :install, :enter, :leave, :frame_key)
        end

        it "hands the specs what steers the testing build" do
          expect(described_class.testing).to respond_to(:refuse, :hold_lock, :fast_path=)
        end

        it "hands over the sink a segment is opened by" do
          expect(described_class.sink).to respond_to(:open)
        end

        it "names the kind of each held row, and where a row's length sits in its first word" do
          expect(described_class.rows)
            .to eq(call: 1, return: 3, kwargs: 4, unwind: 5, entry: 6, tail: 0x100, shift: 16)
        end

        it "builds a logger that records under the directory, neither rotating nor holding" do
          expect(loggers).to receive(:new).with(nil, recording_dir: "/tmp/ra", rotation: have_attributes(retain: nil))
                                          .and_call_original

          expect(described_class.logger(recording_dir: "/tmp/ra")).to respond_to(:log_call, :finish!)
        end

        it "builds a logger that rotates, retains, holds and sizes its ring as asked" do
          rolls = satisfy { |policy| policy.roll?(bytes: 0, age: 0, trees: 1) }
          rotation = have_attributes(retain: 10_485_760).and(rolls)
          expect(loggers).to receive(:new).with(nil, recording_dir: "/tmp/ra", rotation:, hold: true, ring: 262_144)
                                          .and_return(:logger)

          expect(described_class.logger(recording_dir: "/tmp/ra", rotate: { max_trees: 1 }, retain: "10MB",
                                        hold: true, ring: 262_144)).to eq :logger
        end
      end

      it "has nothing to steer a build by where the build defines no Testing of its own" do
        allow(described_class).to receive(:const_defined?).with(:Testing, false).and_return(false)

        expect(described_class.testing).to be_nil
      end

      it "reads a size written in bytes, kilobytes or megabytes as a number of bytes" do
        expect(described_class.bytes("256KB")).to eq 262_144
      end

      context "when the extension is not built for this Ruby" do
        before { allow(described_class).to receive(:loaded?).and_return(false) }

        it "refuses to go on, with an error a rescue of StandardError does not swallow" do
          expect { described_class.require! }.to raise_error(Missing)
          expect(Missing.ancestors).to include(LoadError)
        end

        it "passes on what Ruby said of each place it looked for the extension" do
          said = ["cannot load such file -- a", "incompatible library version - b"]
          allow(described_class).to receive(:problems).and_return(said)

          expect { described_class.require! }.to raise_error(
            Missing, %r{^  Ruby said: cannot load such file -- a / incompatible library version - b$}
          )
        end

        it "has no wrapper, no sink and no row kinds to hand over" do
          expect([described_class.wrapper, described_class.sink, described_class.rows]).to eq [nil, nil, {}]
        end

        it "builds no logger, and says the extension is missing" do
          expect { described_class.logger(recording_dir: "/tmp/ra") }.to raise_error(Missing, /not built/)
        end

        it "says which Ruby and platform it is missing for" do
          missing_for = "Ruby #{RUBY_VERSION} on #{RUBY_PLATFORM}"

          expect { described_class.require! }.to raise_error(Missing, /#{Regexp.escape(missing_for)}/)
        end

        it "tells a Ruby that has no extension to record in Ruby alone, and nothing about building" do
          stub_const("RUBY_ENGINE", "jruby")

          expect(described_class.missing).to include("config.mechanism = :pure")
          expect(described_class.missing).not_to match(/pristine|rake compile/)
        end

        it "tells an installed gem to rebuild itself, and nothing about compiling a checkout" do
          allow(described_class).to receive(:installed?).and_return(true)

          expect(described_class.missing).to include("gem pristine runtime_analysis")
          expect(described_class.missing).not_to include("rake compile")
        end

        it "tells a checkout used by path to compile in its own directory, and nothing about pristine" do
          allow(described_class).to receive(:installed?).and_return(false)

          expect(described_class.missing).to include("cd #{described_class.root} && bundle exec rake compile")
          expect(described_class.missing).not_to include("pristine")
        end
      end

      it "is rooted at the directory that holds its lib" do
        expect(File).to exist(File.join(described_class.root, "lib/runtime_analysis/native.rb"))
      end

      describe "whether it is an installed gem" do
        def installed_under(gem_path)
          allow(Gem).to receive(:path).and_return(gem_path)
          described_class.installed?
        end

        it "is, where its directory sits in the gems of a Gem.path entry" do
          allow(described_class).to receive(:root).and_return("/gem_home/gems/runtime_analysis-1.0.0")

          expect(installed_under(["/nowhere", "/gem_home"])).to be true
        end

        it "is not, where no Gem.path entry holds it among its gems" do
          home = File.dirname(described_class.root)

          expect(installed_under(["/nowhere", home, File.dirname(home)])).to be false
        end

        it "is not, where its directory only sits beside the gems, in one whose name starts the same" do
          allow(described_class).to receive(:root).and_return("/gem_home/gems_checkout/runtime_analysis")

          expect(installed_under(["/gem_home"])).to be false
        end
      end
    end
  end
end
