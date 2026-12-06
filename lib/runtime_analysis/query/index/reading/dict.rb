# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        class Dict
          MISSING = ""

          def initialize(pid:)
            @pid = pid
            @strings = {}
            @paths = {}
          end

          def define_path(id, parent_id, callee, call_file, call_line)
            @paths[id] = Path.new(id, @paths[parent_id], callee, call_file, call_line)
          end

          def path(id)
            @paths.fetch(id, UNKNOWN_PATH)
          end

          def tree(number_or_whole_name)
            number_or_whole_name.instance_of?(Integer) ? "#{@pid}-#{number_or_whole_name}" : number_or_whole_name
          end

          def define(id, string)
            @strings[id] = string
          end

          def resolve(id)
            @strings.fetch(id, MISSING)
          end

          def resolve_line(value)
            value if value && value >= 0
          end
        end
      end
    end
  end
end
