# frozen_string_literal: true

require_relative "record"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Rerun
        COMMAND = %w[bundle exec rspec].freeze
        LABEL = "rerun"

        def self.command(argv, line, graphs, out)
          command = argv.slice!(argv.index("--") || argv.size..).drop(1)
          line.parse!(argv)
          file = argv.shift or raise ArgumentError, "rerun needs a file"
          on(line, graphs, out).call(file, command)
        end

        def self.on(line, graphs, out)
          environment = Record.environment(line.root, line.recording)
          new(-> { graphs.load(line.recording) }, Project.new(line.root), environment: environment, out: out)
        end

        def initialize(recording, project, environment:, out:, run: Kernel.public_method(:system))
          @recording = recording
          @project = project
          @environment = environment
          @out = out
          @run = run
        end

        def call(file, command = [])
          file = @project.relative(File.expand_path(file, @project.root))
          examples = examples_for(file)
          examples.empty? ? nothing_reaches(file) : record(file, examples, command)
        end

        private

        def record(file, examples, command)
          @out.puts "ra: recording #{examples == [file] ? file : "#{counted(examples)} #{file}"}"
          @run.call(@environment.to_h(LABEL), *runner(command), *examples, chdir: @project.root) ? 0 : 1
        end

        def nothing_reaches(file)
          @out.puts "ra: no recorded example reaches #{file}"
          1
        end

        def counted(examples)
          examples.size == 1 ? "1 example that reaches" : "#{examples.size} examples that reach"
        end

        def runner(command)
          command.empty? ? COMMAND : command
        end

        def examples_for(file)
          spec?(file) ? [file] : recorded(file)
        end

        def spec?(file)
          @project.spec_file?(file) || file.start_with?("spec/", "test/")
        end

        def recorded(file)
          entries = closest_first(reaching(file)).map { |tree| tree.entry_point.delete_prefix("./") }
          entries.uniq.select { |example| exists?(example) }
        end

        def closest_first(trees)
          trees.sort_by { |tree| tree.nodes.size }
        end

        def reaching(file)
          @recording.call.trees.select(&:spec?).select do |tree|
            tree.nodes.any? { |node| @project.relative(node.callee.file) == file }
          end
        end

        def exists?(example)
          File.exist?(File.expand_path(example.sub(/:\d+\z/, ""), @project.root))
        end
      end
    end
  end
end
