# frozen_string_literal: true

module RuntimeAnalysis
  module Native
    class Sink
      def self.rows
        { call: ROW_CALL, return: ROW_RETURN, kwargs: ROW_KWARGS, unwind: ROW_UNWIND,
          entry: ROW_ENTRY, tail: ROW_TAIL, shift: ROW_SHIFT }
      end
    end
  end
end
