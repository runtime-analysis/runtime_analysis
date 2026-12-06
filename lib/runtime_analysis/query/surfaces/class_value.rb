# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Surfaces
      module ClassValue
        NAMED = /\A#<Class:(.+)>\z/

        module_function

        def of(name)
          name[NAMED, 1]
        end
      end
    end
  end
end
