# frozen_string_literal: true

require "runtime_analysis/query/index"
require "runtime_analysis/query/surfaces/crystallise/seen"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        RSpec.describe Seen do
          let(:relation) { Index.shape(classes: { "Authoring::Book::ActiveRecord_Relation" => 2, "Array" => 1 }) }
          let(:doubled) { Index.shape(classes: { "RSpec::Mocks::InstanceVerifyingDouble" => 3, "Vx::Lesson" => 1 }) }

          it "names the classes a value was seen as" do
            expect(described_class.type(relation)).to eq %w[Authoring::Book::ActiveRecord_Relation Array]
            expect(described_class.type(doubled)).to eq ["Vx::Lesson"]
          end

          it "offers the stricter reading a signature enforced as the code runs needs" do
            expect(described_class.enforced.type(relation)).to eq %w[ActiveRecord::Relation Array]
            expect(described_class.enforced.type(doubled)).to be_nil
          end
        end
      end
    end
  end
end
