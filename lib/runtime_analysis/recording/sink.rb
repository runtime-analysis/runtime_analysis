# frozen_string_literal: true

require "runtime_analysis/native"
require_relative "ruby_sink"

module RuntimeAnalysis
  module Recording
    module Sink
      module_function

      def build(config)
        return RubySink.new(config.recording_dir) if config.mechanism == :pure

        Native.logger(recording_dir: config.recording_dir, rotate: config.rotate, retain: config.retain,
                      hold: config.errors_only ? true : false, ring: config.ring)
      end
    end
  end
end
