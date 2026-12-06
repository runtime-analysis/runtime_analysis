# frozen_string_literal: true

require "runtime_analysis/native"
require_relative "class_name"

module RuntimeAnalysis
  module Trace
    class Recorder
      module FrameKey
        MASK = (1 << 62) - 1

        if Native.loaded?
          WRAPPER = Native.wrapper

          def self.of(id, receiver, _entry) = WRAPPER.frame_key(id, receiver)
        else
          BY_METHOD = 2_654_435_761
          BY_CLASS = 40_503

          def self.of(id, receiver, entry)
            ((id * BY_METHOD) ^ entry.fetch(6).to_i ^ (ClassName.class_of(receiver).object_id * BY_CLASS)) & MASK
          end
        end
      end
    end
  end
end
