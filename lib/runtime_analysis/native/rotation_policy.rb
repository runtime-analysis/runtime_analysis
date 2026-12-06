# frozen_string_literal: true

require_relative "byte_size"

module RuntimeAnalysis
  module Native
    class RotationPolicy
      MODES = { any: :any?, all: :all? }.freeze

      attr_reader :retain

      def initialize(max_bytes: nil, max_age: nil, max_trees: nil, mode: :any, retain: nil)
        @retain = ByteSize.parse(retain)
        @limits = { bytes: ByteSize.parse(max_bytes), age: max_age, trees: max_trees }.compact
        @combined = MODES.fetch(mode) { raise ArgumentError, "unknown rotation mode #{mode.inspect}, use :any or :all" }
      end

      def roll?(bytes:, age:, trees:)
        return false if @limits.empty?

        { bytes: bytes, age: age, trees: trees }
          .slice(*@limits.keys)
          .map { |dimension, value| value >= @limits.fetch(dimension) }
          .public_send(@combined)
      end
    end
  end
end
