# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require_relative "scratch_directory"
require_relative "recorded_fixture"

module RuntimeAnalysis
  module Query
    module StubbedProject
      SPEC = <<~RUBY
        RSpec.describe Fx::Enrollment do
          it "unlocks the next book" do
            curriculum = instance_double(Fx::Curriculum)
            allow(curriculum).to receive(:unlocked_for).and_return([:geometry])
            book = instance_double(Fx::Book, unlocked?: true, title: "Algebra")
            report = instance_double(Fx::Report, legacy_totals: 0)
            allow(curriculum).to receive(:next_after).and_return(nil)
          end
        end
      RUBY

      module_function

      def root
        @root ||= build
      end

      def build
        dir = ScratchDirectory.make("ra-stubbed")
        FileUtils.mkdir_p(File.join(dir, "spec", "models"))
        FileUtils.cp_r(File.join(File.dirname(RecordedFixture.dir), "app"), dir)
        File.write(File.join(dir, "spec", "models", "enrollment_spec.rb"), SPEC)
        dir
      end
    end
  end
end
