# frozen_string_literal: true

require "json"
require "runtime_analysis/errors"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        class Declared
          Route = Struct.new(:verb, :path, :action)
          FILES = "declared.*.json"
          PID = /\.(\d+)\.json\z/

          attr_reader :routes, :jobs, :mailers, :channels, :hooks

          def self.newest(dir, runs)
            said = Dir.glob(File.join(dir, FILES)).filter_map { |file| read(file, runs) }
            said.max_by(&:first)&.last
          end

          def self.read(file, runs)
            said = JSON.parse(File.read(file))
            [started(file, runs), new(said)] if said.instance_of?(Hash)
          rescue SystemCallError, Errors.unreadable_json
            nil
          end

          def self.started(file, runs)
            runs[file[PID, 1].to_i]&.started_at.to_s
          end

          def initialize(said)
            @routes = said["routes"]&.map { |route| Route.new(*route) }
            @jobs, @mailers, @channels = said.values_at("jobs", "mailers", "channels")
            @hooks = said["hooks"].to_h
          end
        end
      end
    end
  end
end
