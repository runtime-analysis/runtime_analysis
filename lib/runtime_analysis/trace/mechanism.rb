# frozen_string_literal: true

require_relative "mechanism/wrapper"
require_relative "mechanism/ruby_wrapper"
require_relative "mechanism/pure_wrapper"
require_relative "mechanism/native_sync"
require_relative "mechanism/native_asks"
require_relative "mechanism/block_entries"

module RuntimeAnalysis
  module Trace
    module Mechanism
      WRAPPERS = { native: ->(_tier) { Wrapper.new }, ruby: ->(tier) { RubyWrapper.new(tier: tier) },
                   pure: ->(tier) { PureWrapper.new(tier: tier) } }.freeze
      NAMES = WRAPPERS.keys.freeze

      def self.wrapper(name, tier:)
        WRAPPERS.fetch(name) { raise ArgumentError, unknown(name) }.call(tier)
      end

      def self.entries = [NativeSync, NativeAsks, BlockEntries]

      def self.unknown(name)
        "mechanism must be one of #{NAMES.map(&:inspect).join(", ")}, not #{name.inspect}"
      end
    end
  end
end
