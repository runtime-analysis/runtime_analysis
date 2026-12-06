# frozen_string_literal: true

module RuntimeAnalysis
  module Trace
    class Installer
      class Probe
        EVERY = "*"
        NAME = ::Module.instance_method(:name)

        def initialize(identities)
          @identities = Set.new(identities)
          @every = @identities.include?(EVERY)
        end

        def covers?(target, name, class_method)
          @every || @identities.include?(identity(target, name, class_method))
        end

        private

        def identity(target, name, class_method)
          owner = NAME.bind_call(class_method ? target.attached_object : target)
          "#{owner}#{class_method ? "." : "#"}#{name}" if owner
        end
      end
    end
  end
end
