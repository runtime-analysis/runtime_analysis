# frozen_string_literal: true

module RuntimeAnalysis
  module Recording
    RSpec.describe Blob do
      it "names content as git names a blob of it" do
        expect(described_class.id("")).to eq "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"
        expect(described_class.id("hello\n")).to eq "ce013625030ba8dba906f756967f9e9ca394464a"
      end

      it "counts the bytes of the content, not its characters" do
        expect(described_class.id("é\n")).to eq Digest::SHA1.hexdigest("blob 3\0é\n")
      end
    end
  end
end
