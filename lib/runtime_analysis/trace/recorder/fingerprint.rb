# frozen_string_literal: true

require_relative "class_name"

module RuntimeAnalysis
  module Trace
    class Recorder
      module Fingerprint
        HASH = ::Kernel.instance_method(:hash)
        KLASS = ::Kernel.instance_method(:class)
        BYTESIZE = ::String.instance_method(:bytesize)
        IDENTITY = 0
        PRINT = 1
        LONGEST_STRING = 128
        PRINTS = (1 << 62) - 1

        module_function

        def of(value)
          small?(value) ? [PRINT, print(value)] : [IDENTITY, ClassName.id_of(value)]
        end

        def identity(value) = [IDENTITY, ClassName.id_of(value)]

        def print(value)
          ([HASH.bind_call(KLASS.bind_call(value)), HASH.bind_call(value)].hash % PRINTS) + 1
        end

        def small?(value)
          case value
          when Integer, Float, Symbol, nil, true, false then true
          when String then BYTESIZE.bind_call(value) <= LONGEST_STRING
          else false
          end
        end
      end
    end
  end
end
