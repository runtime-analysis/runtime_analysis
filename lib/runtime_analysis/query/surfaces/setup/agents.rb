# frozen_string_literal: true

# no-unit-test: asserted through ../setup_spec.rb, with stand-in executables on a PATH of its own.

require "runtime_analysis/platform"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Setup
        class Agents
          PASTE = "Run `ra setup --print` and follow the steps it prints."

          Agent = Struct.new(:name, :executable, :prompted)
          KNOWN = [
            Agent.new("Claude Code", "claude", ->(prompt) { ["claude", prompt] }),
            Agent.new("Codex", "codex"), Agent.new("Gemini CLI", "gemini"), Agent.new("Cursor", "cursor-agent"),
            Agent.new("Aider", "aider"), Agent.new("opencode", "opencode")
          ].freeze

          def initialize(out, path, start)
            @out = out
            @path = path.split(Platform.search_path_separator)
            @start = start
          end

          def any?
            found.any?
          end

          def hand_over(name)
            agent = chosen(name)
            return unaided unless agent

            others(agent)
            agent.prompted ? start(agent) : paste(agent)
          end

          private

          def chosen(name)
            named(name) || found.first
          end

          def unaided
            @out.puts "No coding agent found on your PATH. These are the steps:\n\n#{Setup.steps}"
          end

          def found
            @found ||= KNOWN.select { |agent| @path.any? { |dir| File.executable?(File.join(dir, agent.executable)) } }
          end

          def named(name)
            return unless name

            found.find { |agent| agent.executable == name } or raise ArgumentError, "#{name} is not on your PATH"
          end

          def others(agent)
            rest = found - [agent]
            @out.puts "Also found: #{rest.map(&:name).join(", ")}. Pick one with --agent NAME." if rest.any?
          end

          def start(agent)
            @out.puts "Starting #{agent.name} with the setup steps. `ra setup --print` shows them."
            @start.call(*agent.prompted.call(Setup.steps))
          end

          def paste(agent)
            @out.puts "#{agent.name} is installed. Start it in this directory and give it this:\n\n  #{PASTE}"
          end
        end
      end
    end
  end
end
