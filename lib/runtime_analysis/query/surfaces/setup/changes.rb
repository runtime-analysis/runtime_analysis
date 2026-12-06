# frozen_string_literal: true

# no-unit-test: asserted through ../setup_spec.rb, which reads every file these change.

module RuntimeAnalysis
  module Query
    module Surfaces
      class Setup
        class Changes
          Row = Struct.new(:status, :file, :note)

          ADD = ["bundle", "add", "runtime_analysis", "--group", "development, test"].freeze
          INITIALIZER = "config/initializers/runtime_analysis.rb"
          IGNORED = %r{^/?tmp(/\*?)?$|runtime_analysis}
          ROUTES = "config/routes.rb"
          MOUNT = "to watch a running server, mount RuntimeAnalysis::Web behind your auth: ra setup --print"
          NO_HELPER = "no spec_helper.rb or test_helper.rb"
          NO_GEMFILE = "there is none. Add runtime_analysis however this project takes gems"
          CONFIGURATION = <<~RUBY
            if ENV["RUNTIME_ANALYSIS_ENABLED"]
              RuntimeAnalysis.configure do |c|
                c.included = %%w[%<code>s]
                c.recording_dir = ENV.fetch("RUNTIME_ANALYSIS_OUTPUT", "tmp/runtime_analysis")
                c.tier = ENV.fetch("RUNTIME_ANALYSIS_TIER", "raises")
              end
              RuntimeAnalysis.start!
              at_exit { RuntimeAnalysis.finish! }
            end
          RUBY

          def initialize(project, run)
            @project = project
            @run = run
          end

          def rows
            named_before_configuring = naming
            [gemfile, configuration, named_before_configuring, gitignore, endpoint].compact
          end

          private

          def has?(file, text)
            @project.read(file).include?(text)
          end

          def gemfile
            return Row.new(:you, "Gemfile", NO_GEMFILE) unless @project.exist?("Gemfile")
            return Row.new(:already, "Gemfile", "has runtime_analysis") if has?("Gemfile", "runtime_analysis")

            add
          end

          def add
            return Row.new(:done, "Gemfile", "added runtime_analysis") if @run.call(*ADD, chdir: @project.root)

            Row.new(:you, "Gemfile", %(run: bundle add runtime_analysis --group "development, test"))
          end

          def configuration
            place = @project.rails? ? INITIALIZER : @project.helper
            return Row.new(:you, NO_HELPER, "configure recording before your code loads: ra setup --print") unless place
            return Row.new(:already, place, "configures recording") if has?(place, "RuntimeAnalysis.configure")

            configure(place)
            Row.new(:done, place, "records when RUNTIME_ANALYSIS_ENABLED is set")
          end

          def configure(place)
            settings = format(CONFIGURATION, code: @project.code.join(" "))
            return @project.write(place, settings) if @project.rails?

            @project.prepend_below_opening_comments(place, %(require "runtime_analysis"\n#{settings}))
          end

          def naming
            helper = @project.helper
            return Row.new(:you, NO_HELPER, "name each test in the recording: ra setup --print") unless helper
            return Row.new(:already, helper, "names each test") if has?(helper, hook)

            @project.prepend_below_opening_comments(helper, "#{hook}\n")
            Row.new(:done, helper, "names each test in the recording")
          end

          def hook
            %(require "runtime_analysis/#{@project.framework}")
          end

          def endpoint
            return unless @project.rails?
            return Row.new(:already, ROUTES, "mounts the stats endpoint") if has?(ROUTES, "RuntimeAnalysis::Web")

            Row.new(:optional, ROUTES, MOUNT)
          end

          def gitignore
            ignored = @project.read(".gitignore").match?(IGNORED)
            return Row.new(:already, ".gitignore", "ignores the recording") if ignored

            @project.append(".gitignore", "tmp/runtime_analysis/\n")
            Row.new(:done, ".gitignore", "ignores tmp/runtime_analysis/")
          end
        end
      end
    end
  end
end
