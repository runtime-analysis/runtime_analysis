# frozen_string_literal: true

# no-unit-test: wording only; asserted through command_line_spec.rb and cli_spec.rb.

module RuntimeAnalysis
  module Query
    module Surfaces
      class Cli
        module Usage
          GENERAL = "Usage: ra <tool> [argument] [options]\n\nOptions:"

          module_function

          def for(tool)
            return GENERAL unless tool

            "#{call(tool)}\n\n#{tool.description}\n#{argument(tool.positional)}\nOptions:"
          end

          def call(tool)
            positional = tool.positional
            "Usage: ra #{tool.tool_name}#{" <#{positional.name}>" if positional} [options]"
          end

          def argument(positional)
            "\nArguments:\n    <#{positional.name}>  #{positional.description}\n" if positional
          end
        end
      end
    end
  end
end
