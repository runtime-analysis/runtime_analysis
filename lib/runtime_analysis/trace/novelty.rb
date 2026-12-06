# frozen_string_literal: true

require "runtime_analysis/native"
require_relative "pure"

module RuntimeAnalysis
  module Trace
    class Novelty < (Native.loaded? ? Object : Pure.novelty)
      DEFAULT_RESAMPLE = 64

      def initialize(resample: DEFAULT_RESAMPLE)
        super()
        self.resample = resample
      end
    end
  end
end
