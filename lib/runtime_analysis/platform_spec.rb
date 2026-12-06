# frozen_string_literal: true

require "rbconfig"

module RuntimeAnalysis
  RSpec.describe Platform do
    it "reads the clock that never goes back, in seconds" do
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(12.5)

      expect(described_class.monotonic_seconds).to eq 12.5
    end

    it "names where unwanted output goes" do
      expect(described_class.discard).to eq File::NULL
    end

    it "names what separates the directories of a search path" do
      expect(described_class.search_path_separator).to eq File::PATH_SEPARATOR
    end

    it "names the way to ask after a child without waiting for it" do
      expect(described_class.without_waiting).to eq Process::WNOHANG
    end

    it "names what a finished process leaves behind" do
      expect(described_class.exit_status).to be Process::Status
    end

    it "names the size nothing is larger than" do
      expect(described_class.unbounded).to eq Float::INFINITY
    end

    it "names the way to open a file for reading without waiting for its writer" do
      expect(described_class.reading_without_waiting).to eq(File::RDONLY | File::NONBLOCK)
    end

    it "names the C compiler this Ruby was built with" do
      expect(described_class.c_compiler).to eq RbConfig::CONFIG.fetch("CC")
    end

    it "names the directory the gem's code is required from" do
      expect($LOADED_FEATURES).to include(File.join(described_class.lib, "runtime_analysis/platform.rb"))
    end

    it "names the directory the gem is kept in, which holds that one and what is packaged beside it" do
      expect(File.join(described_class.gem_root, "lib")).to eq described_class.lib
      expect(File).to exist(File.join(described_class.gem_root, "runtime_analysis.gemspec"))
    end
  end
end
