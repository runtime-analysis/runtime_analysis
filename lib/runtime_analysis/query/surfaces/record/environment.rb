# frozen_string_literal: true

require "runtime_analysis/query/surfaces/setup"
require "runtime_analysis/platform"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        class Environment
          LIB = Platform.lib
          INJECT = "-rruntime_analysis/inject"

          def initialize(root, recording, env: ENV)
            @root = root
            @recording = recording
            @env = env
          end

          def to_h(label = nil)
            kept("OUTPUT" => @recording, "TIER" => "4", "LABEL" => label)
              .merge("DISABLE_SPRING" => "1", **(set_up? ? kept("ENABLED" => "1") : injected))
          end

          def set_up?
            Setup.project(@root).bundled?
          end

          private

          def kept(values)
            values.to_h { |name, value| ["RUNTIME_ANALYSIS_#{name}", @env.fetch("RUNTIME_ANALYSIS_#{name}", value)] }
                  .compact
          end

          def injected
            { "RUBYLIB" => after("RUBYLIB", LIB, Platform.search_path_separator),
              "RUBYOPT" => after("RUBYOPT", INJECT, " "), "RUNTIME_ANALYSIS_ROOT" => @root }
          end

          def after(name, value, separator)
            [@env[name], value].compact.join(separator)
          end
        end
      end
    end
  end
end
