# frozen_string_literal: true

module RuntimeAnalysis
  module Native
    module ByteSize
      UNITS = { "" => 1, "k" => 1024, "m" => 1024**2, "g" => 1024**3, "t" => 1024**4 }.freeze
      PATTERN = /\A\s*(?<number>\d+(?:\.\d+)?)\s*(?<unit>[kmgt]?)b?\s*\z/i

      module_function

      def parse(value)
        return nil if value.nil? || value == false
        return value if value.instance_of?(Integer)

        to_bytes(size_match(value))
      end

      def size_match(value)
        PATTERN.match(value.to_s) or raise ArgumentError, "invalid byte size: #{value.inspect}"
      end

      def to_bytes(match)
        (match[:number].to_f * UNITS.fetch(match[:unit].downcase)).to_int
      end
    end
  end
end
