# frozen_string_literal: true

require "support/recorded_fixture"
require "support/recorded_values"
require "support/stubbed_project"
require "support/written_project"

module RuntimeAnalysis
  module Query
    RSpec.describe "the suite's fixture directories" do
      let(:directories) do
        [RecordedFixture.dir, RecordedValues.root, StubbedProject.root,
         WrittenProject.root("app/shop.rb" => "class Shop; end\n")]
      end

      it "are still there for the suite after a forked example has exited" do
        made = directories
        Process.wait(fork { nil })

        expect(made.reject { |directory| Dir.exist?(directory) }).to eq []
      end
    end
  end
end
