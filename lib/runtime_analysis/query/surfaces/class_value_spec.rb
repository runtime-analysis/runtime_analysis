# frozen_string_literal: true

require "runtime_analysis/query/surfaces/class_value"

module RuntimeAnalysis
  module Query
    module Surfaces
      RSpec.describe ClassValue do
        it "reads the class out of the name Ruby gives its singleton class" do
          expect(described_class.of("#<Class:Fx::Lesson>")).to eq "Fx::Lesson"
        end

        it "reads no class out of the name of an instance" do
          expect(described_class.of("Fx::Lesson")).to be_nil
          expect(described_class.of("an #<Class:Fx::Lesson> inside")).to be_nil
          expect(described_class.of("#<Class:Fx::Lesson>\nmore")).to be_nil
        end
      end
    end
  end
end
