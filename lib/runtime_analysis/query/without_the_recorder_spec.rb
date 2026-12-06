# frozen_string_literal: true

require "open3"
require "rbconfig"
require "stringio"
require "runtime_analysis/query"

module RuntimeAnalysis
  module Query
    RSpec.describe "runtime_analysis/query" do
      it "knows the gem's version with no help from Bundler" do
        script = 'require "runtime_analysis/query"; print RuntimeAnalysis::VERSION'
        paths = $LOAD_PATH.flat_map { |dir| ["-I", dir] }
        version, = Open3.capture2({ "RUBYOPT" => "" }, RbConfig.ruby, "--disable-gems", *paths, "-e", script)

        expect(version).to eq VERSION
      end
    end

    RSpec.describe Query do
      it "loads the recording a directory holds" do
        expect(described_class.load(RecordedFixture.dir).trees).not_to be_empty
      end

      it "lists the segment files a recording directory holds" do
        expect(described_class.segments(RecordedFixture.dir)).to eq Index.segments(RecordedFixture.dir)
      end

      it "answers a command line as the ra command does, with its exit status" do
        status = nil

        expect { status = described_class.cli([]) }.to output(/\Ara: a tool or command is required/).to_stderr
        expect(status).to eq 2
      end

      it "answers the recording format the gem writes" do
        expect(described_class.recording_format).to eq Recording.format_header.last
      end

      it "sets a project up as ra setup does, printing where it is told to" do
        out = StringIO.new

        expect(described_class.setup(["--print"], out)).to eq 0
        expect(out.string).to start_with("# Set up runtime_analysis\n")
      end
    end
  end
end
