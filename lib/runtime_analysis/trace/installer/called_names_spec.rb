# frozen_string_literal: true

require "tmpdir"
require "runtime_analysis/trace/installer/called_names"

module RuntimeAnalysis
  module Trace
    class Installer
      RSpec.describe CalledNames do
        around do |example|
          Dir.mktmpdir do |dir|
            @dir = dir
            example.run
          end
        end

        def write(path, source)
          full = File.join(@dir, path)
          FileUtils.mkdir_p(File.dirname(full))
          File.write(full, source)
        end

        subject(:names) { described_class.in([File.join(@dir, "app"), File.join(@dir, "lib")]) }

        it "collects every method name the source calls" do
          write("app/listener.rb", "class Listener\n  def created(event) = event.payload_type.downcase.camelize\nend\n")

          expect(names).to include(:payload_type, :downcase, :camelize)
        end

        it "collects names written as symbols, which is how a block pass or a send names a method" do
          write("app/titles.rb", "titles = lessons.map(&:title)\nlesson.public_send(:summary)\n")

          expect(names).to include(:title, :summary)
        end

        it "reads every directory it is given, and nothing outside them" do
          write("lib/tasks.rb", "Rake.application.invoke_task")
          write("vendor/skipped.rb", "Vendor.never_called_from_here")

          expect(names).to include(:invoke_task)
          expect(names).not_to include(:never_called_from_here)
        end

        it "passes over a file that does not parse" do
          write("app/broken.rb", "def (")
          write("app/fine.rb", "fine.call_me")

          expect(names).to include(:call_me)
        end

        it "passes over a directory named like a Ruby file" do
          write("app/pages.rb/index.rb", "pages.render_index")
          write("app/fine.rb", "fine.call_me")

          expect(names).to include(:call_me, :render_index)
        end

        it "counts the empty symbol as a name like any other" do
          write("app/blank.rb", 'send(:"")')

          expect(names).to include(:"")
        end
      end
    end
  end
end
