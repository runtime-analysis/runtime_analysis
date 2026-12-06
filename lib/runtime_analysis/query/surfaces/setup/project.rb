# frozen_string_literal: true

# no-unit-test: asserted through ../setup_spec.rb, which sets up projects of each kind.

module RuntimeAnalysis
  module Query
    module Surfaces
      class Setup
        class Project
          HELPERS = { rspec: "spec/spec_helper.rb", minitest: "test/test_helper.rb" }.freeze
          NAMES = { rspec: "RSpec", minitest: "Minitest" }.freeze
          BUNDLE = %w[Gemfile Gemfile.lock].freeze

          attr_reader :root

          def initialize(root)
            @root = root
          end

          def rails?
            exist?("config/application.rb")
          end

          def framework
            HELPERS.keys.find { |name| exist?(HELPERS.fetch(name)) }
          end

          def helper
            HELPERS[framework]
          end

          def bundled?
            BUNDLE.any? { |file| read(file).include?("runtime_analysis") }
          end

          def code
            %w[app lib].select { |dir| File.directory?(path(dir)) }
          end

          def to_s
            [("Rails" if rails?), NAMES[framework], ("code in #{code.join(" and ")}" if code.any?)].compact.join(", ")
          end

          def exist?(file)
            File.exist?(path(file))
          end

          def read(file)
            exist?(file) ? File.read(path(file)) : ""
          end

          def write(file, text)
            FileUtils.mkdir_p(File.dirname(path(file)))
            File.write(path(file), text)
          end

          def append(file, text)
            write(file, "#{ended(read(file))}#{text}")
          end

          def prepend_below_opening_comments(file, text)
            lines = ended(read(file)).lines
            opening = lines.take_while { |line| line.match?(/\A\s*(#.*)?\n\z/) }
            write(file, "#{opening.join}#{text}\n#{lines.drop(opening.size).join}")
          end

          private

          def ended(text)
            text.empty? || text.end_with?("\n") ? text : "#{text}\n"
          end

          def path(file)
            File.join(@root, file)
          end
        end
      end
    end
  end
end
