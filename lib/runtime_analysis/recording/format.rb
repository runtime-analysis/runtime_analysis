# frozen_string_literal: true

require_relative "opcodes"

module RuntimeAnalysis
  module Recording
    module Format
      OPCODE = Opcodes.fetch(:format)

      VERSION = 1

      MEANING = 3

      class Newer < StandardError; end

      module_function

      def opcode = OPCODE
      def version = VERSION
      def meaning = MEANING
      def header = [OPCODE, VERSION]
      def newer = Newer

      def check(version)
        return if version <= VERSION

        raise Newer, "this recording is in format #{version}, and this runtime_analysis reads up to format " \
                     "#{VERSION}. It was recorded by a newer version of the gem: upgrade the one reading it."
      end
    end
  end
end
