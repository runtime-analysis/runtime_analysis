# frozen_string_literal: true

require "tmpdir"

module RuntimeAnalysis
  module RubyParsing
    RSpec.describe Packages do
      it "lists the installed versions of a gem, and none of a gem nobody installed" do
        expect(described_class.installed("rspec-core").map(&:name)).to include("rspec-core")
        expect(described_class.installed("ra-no-such-gem")).to eq []
      end

      it "says whether a version is one a requirement asks for" do
        version = described_class.specification("shelf", "1.4.2").version

        expect(described_class.satisfying?(version, "~> 1.4")).to be true
        expect(described_class.satisfying?(version, "= 1.4.0")).to be false
      end

      it "describes a gem by name and version, and hands it over to be filled in" do
        described = described_class.specification("shelf", "1.4.2") { |gem| gem.summary = "books" }

        expect([described.full_name, described.summary]).to eq ["shelf-1.4.2", "books"]
      end

      it "reads the description of a gem from its gemspec" do
        Dir.mktmpdir do |dir|
          path = File.join(dir, "shelf.gemspec")
          described = described_class.specification("shelf", "1.4.2") { |gem| gem.files = ["lib/shelf.rb"] }
          File.write(path, described.to_ruby)

          expect(described_class.specification_at(path).files).to eq ["lib/shelf.rb"]
        end
      end
    end
  end
end
