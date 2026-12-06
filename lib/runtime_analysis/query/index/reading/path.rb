# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        Path = Struct.new(:id, :parent, :callee, :call_file, :call_line)

        class Path
          def lineage
            @lineage ||= parent ? [*parent.lineage, parent].freeze : [].freeze
          end

          def container(call_file, call_line)
            parent ? parent.callee : Frame.new(MAIN, false, MAIN, call_file, call_line)
          end
        end
      end
    end
  end
end
