# frozen_string_literal: true

module RuntimeAnalysis
  module Native
    RSpec.describe TestingBuild do
      it "names the directory the specs load the extension from" do
        expect($LOAD_PATH).to include described_class.root
      end

      it "hands a child Ruby the testing build ahead of the gem's lib" do
        expect(described_class.load_path)
          .to eq ["-I", described_class.root, "-I", File.expand_path("../../lib", __dir__)]
      end

      it "hands every example the same paths" do
        expect([testing_build_root, testing_load_path]).to eq [described_class.root, described_class.load_path]
      end
    end
  end
end
