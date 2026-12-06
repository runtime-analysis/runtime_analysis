# frozen_string_literal: true

require "runtime_analysis/native/build"

module RuntimeAnalysis
  module Native
    RSpec.describe Build do
      describe ".tag" do
        it "joins the Ruby version and the platform" do
          expect(described_class.tag(version: "3.4.10", platform: "arm64-darwin25")).to eq "3.4.10-arm64-darwin25"
        end

        it "defaults to the running Ruby" do
          expect(described_class.tag).to eq "#{RUBY_VERSION}-#{RUBY_PLATFORM}"
        end
      end

      describe ".feature" do
        it "nests the extension under its build so builds for different Rubies sit side by side" do
          feature = described_class.feature(version: "3.2.0", platform: "riscv64-linux")

          expect(feature).to eq "runtime_analysis/native_ext/3.2.0-riscv64-linux/native_ext"
        end

        it "defaults to the running Ruby" do
          expect(described_class.feature).to eq "runtime_analysis/native_ext/#{described_class.tag}/native_ext"
        end
      end
    end
  end
end
