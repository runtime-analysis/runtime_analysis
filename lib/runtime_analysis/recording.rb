# frozen_string_literal: true

# no-unit-test: recording/recording_spec.rb asserts the facade; the root has no room for it beside this file

require_relative "recording/blob"
require_relative "recording/format"
require_relative "recording/opcodes"
require_relative "recording/raise_ids"
require_relative "recording/run_manifest"
require_relative "recording/seen"

module RuntimeAnalysis
  module Recording
    module_function

    def open(configuration)
      Sink.build(configuration).tap { RunManifest.write(configuration) }
    end

    def close(configuration, logger, files, seen)
      logger.finish!
      RunManifest.pin(configuration, files)
      RunManifest.seen(configuration, seen)
    end

    def seen(configuration)
      return Seen.nothing if configuration.errors_only

      Seen.new { |tally| RunManifest.seen(configuration, tally) }
    end

    def unreported = Seen.new

    def never_wrapped(configuration, methods) = RunManifest.never_wrapped(configuration, methods)

    def runs(dir) = RunManifest.read_all(dir)

    def run(**fields) = RunManifest.run(**fields)

    def opcode(name) = Opcodes.fetch(name)

    def check_format(version) = Format.check(version)

    def newer_format = Format.newer

    def format_header = Format.header

    def blob_id(content, like: nil) = Blob.id(content, like: like)

    def raise_ids = RaiseIds
  end
end
