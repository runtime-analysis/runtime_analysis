# frozen_string_literal: true

# no-unit-test: asserted through recording_spec.rb, which reads every number by Recording.opcode, and ruby_sink_spec.rb.

module RuntimeAnalysis
  module Recording
    module Opcodes
      DICT = 0
      CALL_BEFORE_PATHS = 1
      RETURN = 2
      KWARGS = 3
      UNWIND = 4
      ENTRY = 5
      PATH = 6
      CALL = 7
      ANSWERED = 8
      FORMAT = 9
      HELD = 10
      INNER_ENTRY = 11
      VALUE = 12
      IVARS = 13

      NAMED = { dict: DICT, call_before_paths: CALL_BEFORE_PATHS, return: RETURN, kwargs: KWARGS, unwind: UNWIND,
                entry: ENTRY, path: PATH, call: CALL, answered: ANSWERED, format: FORMAT, held: HELD,
                inner_entry: INNER_ENTRY, value: VALUE, ivars: IVARS }.freeze

      def self.fetch(name) = NAMED.fetch(name)
    end
  end
end
