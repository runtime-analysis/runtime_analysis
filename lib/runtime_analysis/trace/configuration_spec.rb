# frozen_string_literal: true

require "runtime_analysis/trace/configuration"

module RuntimeAnalysis
  module Trace
    RSpec.describe Configuration do
      subject(:config) { described_class.new }

      it "records under tmp/runtime_analysis unless told where" do
        expect(config.recording_dir).to eq "./tmp/runtime_analysis"
      end

      it "records natively on CRuby and in Ruby on any other engine, unless a mechanism is named" do
        on_cruby = config.mechanism
        stub_const("RUBY_ENGINE", "jruby")

        expect([on_cruby, config.mechanism]).to eq %i[native pure]
      end

      it "defaults the traced directories to app and lib" do
        expect(config.included).to eq %w[app lib]
      end

      it "defaults exclusions to empty, rotation to no limit and retain to nil" do
        expect(config.excluded).to eq []
        expect(config.excluded_files).to eq []
        expect(config.rotate).to eq({})
        expect(config.retain).to be_nil
      end

      it "rotates by the limits it is given" do
        config.rotate = { max_bytes: "64MB" }

        expect(config.rotate).to eq(max_bytes: "64MB")
      end

      it "defaults adaptive (novelty-guided) instrumentation off" do
        expect(config.adaptive).to be_falsey
      end

      describe "#ring" do
        it "is 8 MB a recording thread unless set" do
          expect(config.ring).to eq 8 * 1024 * 1024
        end

        it "takes bytes, or a size with its unit" do
          config.ring = 2 * 1024 * 1024
          expect(config.ring).to eq 2_097_152

          config.ring = "512KB"
          expect(config.ring).to eq 524_288
        end

        it "goes back to the default when given nil" do
          config.ring = "1MB"
          config.ring = nil

          expect(config.ring).to eq 8 * 1024 * 1024
        end

        it "refuses a ring too small to hold a request or too large to give every thread" do
          message = /\Aring must be between 64KB and 1GB for each recording thread, not /

          expect { config.ring = 1024 }.to raise_error(ArgumentError, message)
          expect { config.ring = "1KB" }.to raise_error(ArgumentError, /, not "1KB"\z/)
          expect { config.ring = "2GB" }.to raise_error(ArgumentError, message)
          expect { config.ring = -1 }.to raise_error(ArgumentError, message)
          expect(config.ring).to eq 8 * 1024 * 1024
        end

        it "refuses what is not a size" do
          expect { config.ring = "plenty" }.to raise_error(ArgumentError, /invalid byte size/)
        end
      end

      describe "errors-only recording" do
        it "is off unless asked for" do
          expect(config.errors_only).to be_falsey
          expect { config.check! }.not_to raise_error
        end

        it "records at the raises tier unless a tier is named" do
          config.errors_only = true

          expect(config.tier).to eq 4
          expect { config.check! }.not_to raise_error
        end

        it "refuses a tier that leaves out the raise a failed request ended in" do
          config.errors_only = true
          config.tier = :objects

          expect { config.check! }.to raise_error(ArgumentError, /\Aerrors_only .* tier :raises\z/)
        end

        it "refuses the pure mechanism, which records without the native sink" do
          config.errors_only = true
          config.mechanism = :pure

          expect { config.check! }.to raise_error(ArgumentError, /\Aerrors_only .* :pure records without it\z/)
        end

        it "refuses adaptive mode, which would leave a failed request's repeated calls out" do
          config.errors_only = true
          config.adaptive = true

          expect { config.check! }.to raise_error(ArgumentError, /\Aerrors_only cannot be on with adaptive yet: /)
        end

        it "takes an exception leaving a request as the signal unless one is named" do
          expect(config.error_signal).to eq :raise
        end

        it "keeps the signal it is given" do
          config.error_signal = :tracker

          expect(config.error_signal).to eq :tracker
        end
      end

      it "leaves the environment unset until the host names it" do
        expect(config.environment).to be_nil
      end

      describe "what one run is, which the command that starts it says and no project settles" do
        def started_with(env)
          stub_const("ENV", env)
          [config.label, config.probe]
        end

        it "is unlabelled and no probe when the command says neither" do
          expect(started_with({})).to eq [nil, nil]
        end

        it "takes its label from RUNTIME_ANALYSIS_LABEL, so a project that configures itself is labelled too" do
          expect(started_with("RUNTIME_ANALYSIS_LABEL" => "rerun")).to eq ["rerun", nil]
        end

        it "takes the methods a probe looks into from RUNTIME_ANALYSIS_PROBE, a comma between each" do
          expect(started_with("RUNTIME_ANALYSIS_PROBE" => " Shop.price,Till#ring , ,"))
            .to eq [nil, %w[Shop.price Till#ring]]
        end

        it "is no probe when RUNTIME_ANALYSIS_PROBE names no method" do
          expect(started_with("RUNTIME_ANALYSIS_PROBE" => " , ")).to eq [nil, nil]
        end

        it "keeps the label and the probe the host names over the command's" do
          config.label = "suite"
          config.probe = ["Shop.total"]

          expect(started_with("RUNTIME_ANALYSIS_LABEL" => "rerun", "RUNTIME_ANALYSIS_PROBE" => "Shop.price"))
            .to eq ["suite", ["Shop.total"]]
        end
      end

      it "takes a tier by name, keeping its number" do
        config.tier = :objects
        expect(config.tier).to eq 3
        config.tier = "raises"
        expect(config.tier).to eq 4
      end

      it "numbers a tier named for a capture that has no configuration" do
        expect(described_class.tier(:objects)).to eq 3
      end

      it "defaults to tier 1 (call edges only)" do
        expect(config.tier).to eq 1
      end

      it "starts with Ruby's own class builders, and takes more" do
        expect(config.class_builders).to eq [[Data, :define], [Struct, :new]]

        config.class_builders << [Set, :new]

        expect(config.class_builders.last).to eq [Set, :new]
        expect(described_class.new.class_builders).to eq [[Data, :define], [Struct, :new]]
      end

      it "builds an Inclusion honouring the configured directories" do
        config.included = %w[app]
        config.excluded = %w[app/assets]

        inclusion = config.inclusion
        expect(inclusion.include?("app/models/user.rb")).to be true
        expect(inclusion.include?("app/assets/x.rb")).to be false
        expect(inclusion.include?("lib/x.rb")).to be false
      end

      context "with gems to record one call into" do
        let(:rspec) { Gem.loaded_specs.fetch("rspec-core").full_gem_path }

        it "records the first call into a named gem by default" do
          config.include_gems "rspec-core"

          expect(config.inclusion.gem_depth(File.join(rspec, "lib/rspec/core.rb"))).to eq 1
        end

        it "takes a depth, for several gems at once" do
          config.include_gems "rspec-core", "rspec-mocks", depth: 2

          expect(config.gems).to eq("rspec-core" => 2, "rspec-mocks" => 2)
        end

        it "takes a gem's name as a symbol" do
          config.include_gems :rake

          expect(config.gems).to eq("rake" => 1)
        end

        it "says so when a named gem is not in the bundle, since a typo would otherwise record nothing" do
          config.include_gems "no-such-gem"

          expect { config.inclusion }.to raise_error(ArgumentError, "include_gems: no-such-gem is not in the bundle")
        end

        it "includes no gem unless asked" do
          expect(config.gems).to eq({})
        end
      end

      it "carries excluded_files into the Inclusion" do
        config.included = %w[lib]
        config.excluded_files = %w[lib/secret.rb]

        expect(config.inclusion.include?("lib/secret.rb")).to be false
        expect(config.inclusion.include?("lib/ok.rb")).to be true
      end
    end
  end
end
