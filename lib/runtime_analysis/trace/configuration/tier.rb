# frozen_string_literal: true

module RuntimeAnalysis
  module Trace
    class Configuration
      module Tier
        NAMES = { calls: 1, classes: 2, objects: 3, raises: 4 }.freeze
        NUMBERS = NAMES.invert.freeze

        module_function

        def number(value)
          key = value.to_s.strip.downcase
          NAMES[key.to_sym] || (Integer(key) if key.match?(/\A[1-4]\z/)) || raise(ArgumentError, unknown(value))
        end

        def name_of(number)
          NUMBERS.fetch(number) { raise ArgumentError, unknown(number) }
        end

        def unknown(value)
          "tier must be one of #{NAMES.map { |name, n| "#{name.inspect} (#{n})" }.join(", ")}, not #{value.inspect}"
        end
      end
    end
  end
end
