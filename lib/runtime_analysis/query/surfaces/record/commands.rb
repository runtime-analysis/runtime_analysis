# frozen_string_literal: true

require "json"
require "fileutils"
require "runtime_analysis/errors"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        class Commands
          NAME = "commands.json"

          def self.file(env)
            File.join(env["XDG_CONFIG_HOME"] || File.join(Dir.home, ".config"), "runtime_analysis", NAME)
          end

          attr_reader :file

          def initialize(file, root)
            @file = file
            @root = root
          end

          def [](name)
            all.dig(@root, name)
          end

          def []=(name, command)
            FileUtils.mkdir_p(File.dirname(@file))
            File.write(@file, JSON.pretty_generate(all.merge(@root => all.fetch(@root, {}).merge(name => command))))
          end

          private

          def all
            File.exist?(@file) ? JSON.parse(File.read(@file)) : {}
          rescue Errors.unreadable_json
            {}
          end
        end
      end
    end
  end
end
