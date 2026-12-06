# frozen_string_literal: true

# no-unit-test: asserted through ../record_spec.rb, which asks it for each kind of project.

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        class Question
          ASK = "ra: which command should `ra record %<name>s` run?%<offer>s "
          TOLD = "ra: `ra record %<name>s` runs %<offer>s"
          NEEDED = "record needs a command: ra record %<name>s -- <command>"
          RAILS_TESTS = "bin/rails test"

          def initialize(project, out, input)
            @project = project
            @out = out
            @input = input
          end

          def call(name)
            offer = { "test" => tests, "dev" => server }[name]
            answer = @input.tty? ? asked(name, offer) : told(name, offer)
            answer or raise ArgumentError, format(NEEDED, name: name)
          end

          private

          def asked(name, offer)
            @out.print format(ASK, name: name, offer: (" [#{offer}]" if offer))
            typed = @input.gets.to_s.strip
            typed.empty? ? offer : typed
          end

          def told(name, offer)
            @out.puts format(TOLD, name: name, offer: offer) if offer
            offer
          end

          def tests
            return RAILS_TESTS if @project.rails? && @project.framework == :minitest

            Setup.record_command(@project.framework)
          end

          def server
            return "bin/dev" if @project.exist?("bin/dev")

            "bin/rails server" if @project.rails?
          end
        end
      end
    end
  end
end
