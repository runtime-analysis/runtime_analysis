# frozen_string_literal: true

require "runtime_analysis/recording"

module RuntimeAnalysis
  module Fixtures
    module Opcodes
      def op(name) = Recording.opcode(name)
    end

    RSpec.configure { |config| config.include Opcodes }
  end
end
