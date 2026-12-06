# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Tools
      Argument = Struct.new(:name, :type, :required, :description, :positional, keyword_init: true)

      @registry = {}

      class << self
        attr_reader :registry

        def register(tool)
          registry[tool.tool_name] = tool
        end

        def all
          registry.values
        end

        def find(name)
          registry.fetch(name) { raise ArgumentError, "unknown tool #{name.inspect}" }
        end

        def define(&declaration)
          Class.new(Base, &declaration)
        end
      end
    end
  end
end

require_relative "tools/base"
Dir[File.join(__dir__, "tools", "*.rb")].grep_v(/_spec\.rb\z/).sort.each { |file| require file }
