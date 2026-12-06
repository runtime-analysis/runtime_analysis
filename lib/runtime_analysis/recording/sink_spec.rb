# frozen_string_literal: true

require "runtime_analysis/recording/sink"
require "runtime_analysis/trace"
require "tmpdir"

module RuntimeAnalysis
  module Recording
    RSpec.describe Sink do
      let(:config) { Trace.configuration }

      it "builds the native logger with the recording dir and retain" do
        config.recording_dir = "/tmp/ra"
        config.retain = "10MB"
        expect(Native).to receive(:logger)
          .with(recording_dir: "/tmp/ra", rotate: {}, retain: "10MB", hold: false, ring: 8_388_608)
          .and_return(:native_logger)

        expect(described_class.build(config)).to eq :native_logger
      end

      it "builds a native logger that starts a new segment when config.rotate says" do
        Dir.mktmpdir do |dir|
          config.recording_dir = dir
          config.rotate = { max_trees: 1 }
          route = Struct.new(:id, :parent, :frame, :call_file, :call_line)
                        .new(1, nil, ["Book", :title, "app/book.rb", 1, false], "app/main.rb", 9)

          logger = described_class.build(config)
          logger.log_call(stack_uuid: 1, step: 1, path: route, call_file: "app/main.rb", call_line: 9)
          logger.finish!

          expect(Dir.children(dir).map { |file| file[/\d+\z/] }).to contain_exactly("0", "1")
        end
      end

      it "builds no logger for a config.rotate whose mode is mistyped, and says which modes there are" do
        config.rotate = { max_trees: 1, mode: :al }

        expect { described_class.build(config) }.to raise_error(ArgumentError, /\Aunknown rotation mode :al, use /)
      end

      it "builds the logger with the ring size that was set" do
        config.ring = "256KB"
        expect(Native).to receive(:logger).with(hash_including(ring: 262_144)).and_return(:sized)

        expect(described_class.build(config)).to eq :sized
      end

      it "builds a logger that holds for errors-only recording" do
        config.errors_only = true
        expect(Native).to receive(:logger).with(hash_including(hold: true)).and_return(:holding)

        expect(described_class.build(config)).to eq :holding
      end

      it "builds the sink written in Ruby for the pure mechanism, writing to the recording dir" do
        Dir.mktmpdir do |dir|
          config.mechanism = :pure
          config.recording_dir = dir
          expect(Native).not_to receive(:logger)

          sink = described_class.build(config)
          sink.log_entry(stack_uuid: 1, entry_point: "GET /books")
          sink.finish!

          expect(Dir.children(dir)).to eq ["query_parameters.json"]
        end
      end

      it "records nothing in Ruby when the extension is missing, and says so instead" do
        allow(Native).to receive(:loaded?).and_return(false)

        expect { described_class.build(config) }.to raise_error(LoadError, /not built/)
      end
    end
  end
end
