# frozen_string_literal: true

require "runtime_analysis/native"
require_relative "pure"

module RuntimeAnalysis
  module Trace
    class State < (Native.loaded? ? Object : Pure.state)
      KEY = :runtime_analysis_state

      def self.current
        Thread.current[KEY] ||= new
      end
    end
  end
end
