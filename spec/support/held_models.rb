# frozen_string_literal: true

require "runtime_analysis"
require "tmpdir"
require "fileutils"
require "securerandom"
require_relative "named_constants"

module RuntimeAnalysis
  module Trace
    module HeldModels
      def model_file(name) = File.join(@dir, "app/models/#{name}.rb")

      def write_models
        FileUtils.mkdir_p(File.join(@dir, "app/models"))
        models.each { |name, source| File.write(model_file(name), "module #{space}\n#{source}end\n") }
      end

      def record_models
        hold = Hold.new(logger: logger, signal: :tracker)
        Trace.start(logger: logger, inclusion: Inclusion.new(included: [File.join(@dir, "app")]),
                    capture: Capture.new(mechanism: mechanism, tier: 4, hold: hold))
        models.each_key { |name| load model_file(name) }
      end

      def origin(request = "GET /report")
        Trace.request(request) do
          yield
          nil
        rescue StandardError => e
          Trace.nil_origin(e, root: @dir)
        end
      end

      def stop_recording_models = Trace.stop
    end

    RSpec.shared_context "with models recorded in a held request" do
      include HeldModels

      around do |example|
        Dir.mktmpdir do |dir|
          @dir = File.realpath(dir)
          example.run
        end
      end

      let(:space) { "NilFx#{SecureRandom.hex(4)}" }
      let(:logger) { Native.logger(recording_dir: File.join(@dir, "rec"), hold: true) }
      let(:fx) { Object.const_get(space).extend(NamedConstants) }

      before do
        write_models
        record_models
      end

      after do
        stop_recording_models
        logger.finish!
      end
    end
  end
end
