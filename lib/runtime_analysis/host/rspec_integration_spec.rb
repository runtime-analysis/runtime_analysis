# frozen_string_literal: true

require "runtime_analysis"
require "runtime_analysis/host/rspec_integration"
require "runtime_analysis/host/minitest_integration"

module RuntimeAnalysis
  module Host
    RSpec.describe RSpecIntegration do
      it "stamps each example's location as the entry point while it runs" do
        recorded = nil
        example = instance_double(SpecFramework.running_example, location: "./spec/models/book_spec.rb:12")
        allow(example).to receive(:run) { recorded = RuntimeAnalysis.entry_point }
        config = instance_double(SpecFramework.configuration)
        allow(config).to receive(:around) { |&hook| hook.call(example) }

        described_class.install(config)

        expect(recorded).to eq "./spec/models/book_spec.rb:12"
        expect(RuntimeAnalysis.entry_point).to be_nil
      end

      it "is installed in the configuration RSpec yields, once asked to" do
        config = instance_double(SpecFramework.configuration, around: nil)
        allow(RSpec).to receive(:configure).and_yield(config)
        described_class.follow

        expect(config).to have_received(:around)
      end
    end

    RSpec.describe "RuntimeAnalysis.follow",
                   mutant_expression: %w[RuntimeAnalysis.follow RuntimeAnalysis::Host.follow] do
      before do
        allow(RSpecIntegration).to receive(:follow)
        allow(MinitestIntegration).to receive(:follow)
      end

      it "names each RSpec example the entry point of what it records" do
        RuntimeAnalysis.follow(:rspec)

        expect(RSpecIntegration).to have_received(:follow)
        expect(MinitestIntegration).not_to have_received(:follow)
      end

      it "names each Minitest test the entry point of what it records" do
        RuntimeAnalysis.follow(:minitest)

        expect(MinitestIntegration).to have_received(:follow)
        expect(RSpecIntegration).not_to have_received(:follow)
      end

      it "follows no framework it does not know" do
        expect(RuntimeAnalysis.follow(:cucumber)).to be_nil
        expect(RSpecIntegration).not_to have_received(:follow)
        expect(MinitestIntegration).not_to have_received(:follow)
      end
    end
  end
end
