# frozen_string_literal: true

# no-unit-test: asserted through state_spec.rb and novelty_spec.rb, which run the Ruby stand-ins it answers.

require_relative "pure/state"
require_relative "pure/novelty"

module RuntimeAnalysis
  module Trace
    module Pure
      def self.state = State
      def self.novelty = Novelty
    end
  end
end
