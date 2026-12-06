# frozen_string_literal: true

require "runtime_analysis/query/index"
require_relative "crystallise/seen"
require_relative "crystallise/subject"
require_relative "crystallise/rbs_file"
require_relative "crystallise/sorbet_edit"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        WRITERS = { sorbet: SorbetEdit, rbs: RbsFile }.freeze
        SEEN = { sorbet: Seen.enforced, rbs: Seen }.freeze
        FLAGS = %w[--sorbet --rbs --write].freeze
        NOTATION_DIRECTORY = { sorbet: "sorbet", rbs: "sig" }.freeze

        class << self
          def command(argv, line, graphs, out)
            flags = argv & FLAGS
            files = argv - flags
            line.parse!(files)
            raise ArgumentError, "crystallise needs a file" if files.empty?

            on(line, graphs, out).call(files, notation: notation(flags, line.root), write: flags.include?("--write"))
          end

          def on(line, graphs, out)
            new(graphs.load(line.recording), Project.new(line.root), out: out)
          end

          def notation(flags, root)
            asked = WRITERS.keys.select { |name| flags.include?("--#{name}") }
            chosen = asked.empty? ? kept(root) : asked
            chosen.size == 1 ? chosen.first : raise(ArgumentError, "crystallise needs --sorbet or --rbs")
          end

          def kept(root)
            NOTATION_DIRECTORY.select { |_, directory| File.directory?(File.join(root, directory)) }.keys
          end
        end

        def initialize(graph, project, out:)
          @graph = Index.as_named(graph, project)
          @shapes = Index.shapes(@graph, classes_only: true)
          @project = project
          @out = out
        end

        def call(files, notation:, write: false)
          files.map { |file| one(@project.relative(File.expand_path(file, @project.root)), notation, write) }.max
        end

        private

        def one(file, notation, write)
          subject = subject(file, notation)
          return say("no run called a method of #{file}", 1) unless subject.seen?

          writer = WRITERS.fetch(notation).new(subject)
          writer.count.zero? ? say("no #{writer.noun} to add to #{file}", 1) : finish(writer, write)
        end

        def subject(file, notation)
          Subject.new(file, File.read(File.join(@project.root, file)), [@graph, @shapes], SEEN.fetch(notation))
        end

        def finish(writer, write)
          write ? save(writer) : show(writer)
        end

        def show(writer)
          @out.print writer.preview
          0
        end

        def save(writer)
          return say("wrote #{counted(writer)} to #{writer.target}", 0) if writer.save(@project.root)

          say("#{writer.target} was not written by ra crystallise and is left as it is", 1)
        end

        def counted(writer)
          "#{writer.count} #{writer.noun}#{"s" unless writer.count == 1}"
        end

        def say(message, status)
          @out.puts "ra: #{message}"
          status
        end
      end
    end
  end
end
