# frozen_string_literal: true

module RuntimeAnalysis
  module Recording
    module RaiseIds
      ABSENT = -1

      def self.of(raised_at, missing)
        file, line = raised_at
        name, receiver = missing
        [file, name, receiver].map { |string| string ? yield(string) : ABSENT }.insert(1, line || ABSENT)
      end
    end
  end
end
