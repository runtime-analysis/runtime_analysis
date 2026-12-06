# frozen_string_literal: true

require_relative "class_name"

module RuntimeAnalysis
  module Trace
    class Recorder
      module RaiseSite
        LOCATIONS = ::Exception.instance_method(:backtrace_locations)
        NAME = ::NameError.instance_method(:name)
        RECEIVER = ::NameError.instance_method(:receiver)

        module_function

        def of(error)
          location = LOCATIONS.bind_call(error)&.first
          location && [location.path, location.lineno]
        end

        def missing(error)
          # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
          return unless NameError === error
          # rubocop:enable Style/CaseEquality

          [NAME.bind_call(error).to_s, receiver_class(error)]
        end

        def receiver_class(error)
          ClassName.of(RECEIVER.bind_call(error))
        rescue ArgumentError
          nil
        end
      end
    end
  end
end
