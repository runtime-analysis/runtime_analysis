# frozen_string_literal: true

require "runtime_analysis/trace/inclusion"

module RuntimeAnalysis
  module Trace
    RSpec.describe Inclusion do
      def abs(path) = File.expand_path(path)

      describe ".default_directories" do
        it "names the directories a recording includes when it is told none" do
          expect(described_class.default_directories).to eq %w[app lib]
          expect(described_class.new.include?(abs("app/models/book.rb"))).to be true
        end
      end

      describe "#gem_depth" do
        subject(:inclusion) do
          described_class.new(included: %w[app], gems: { "/gems/values-1.8.0" => 1, "/gems/sidekiq-7.0" => 2 })
        end

        it "says how deep into an included gem a recording goes, for a file inside it" do
          expect(inclusion.gem_depth("/gems/values-1.8.0/lib/values.rb")).to eq 1
          expect(inclusion.gem_depth("/gems/sidekiq-7.0/lib/sidekiq/client.rb")).to eq 2
        end

        it "has none for the app's own files, for other gems and for a method with no source" do
          expect(inclusion.gem_depth("app/models/book.rb")).to be_nil
          expect(inclusion.gem_depth("/gems/values-1.8.0-extra/lib/x.rb")).to be_nil
          expect(inclusion.gem_depth(nil)).to be_nil
        end

        it "does not make a gem's files the app's own" do
          expect(inclusion.include?("/gems/values-1.8.0/lib/values.rb")).to be false
        end

        it "finds a gem and a file both given from the directory the program runs in" do
          vendored = described_class.new(gems: { "vendor/gems/values" => 3 })

          expect(vendored.gem_depth("vendor/gems/values/lib/values.rb")).to eq 3
        end
      end

      describe "#gems?" do
        it "says whether any gem is included" do
          expect(described_class.new(gems: { "/gems/values-1.8.0" => 1 }).gems?).to be true
          expect(described_class.new.gems?).to be false
        end
      end

      describe "#include?" do
        subject(:inclusion) { described_class.new(included: %w[app lib]) }

        it "includes a file under an included directory" do
          expect(inclusion.include?("app/models/book.rb")).to be true
          expect(inclusion.include?("lib/thing.rb")).to be true
        end

        it "excludes a file outside every included directory" do
          expect(inclusion.include?("/usr/lib/ruby/3.2.0/set.rb")).to be false
          expect(inclusion.include?("config/routes.rb")).to be false
        end

        it "treats a nil path as excluded (this is how core/C methods are skipped)" do
          expect(inclusion.include?(nil)).to be false
        end

        it "matches on directory boundaries, not bare prefixes" do
          expect(inclusion.include?("application/x.rb")).to be false
        end

        it "includes a file that is named on its own where a directory would be" do
          expect(described_class.new(included: %w[lib/thing.rb]).include?("lib/thing.rb")).to be true
        end

        it "takes one directory where a list is expected, and nothing where there is none to exclude" do
          inclusion = described_class.new(included: "app", excluded: nil, excluded_files: nil)

          expect([inclusion.include?("app/x.rb"), inclusion.include?("lib/x.rb")]).to eq [true, false]
        end

        it "excludes a directory nested under an included one" do
          inclusion = described_class.new(included: %w[app], excluded: %w[app/assets])
          expect(inclusion.include?("app/models/book.rb")).to be true
          expect(inclusion.include?("app/assets/x.rb")).to be false
        end

        it "excludes a specific file even inside an included directory" do
          inclusion = described_class.new(included: %w[lib], excluded_files: %w[lib/secret.rb])
          expect(inclusion.include?("lib/thing.rb")).to be true
          expect(inclusion.include?("lib/secret.rb")).to be false
        end

        it "defaults to app and lib" do
          inclusion = described_class.new
          expect(inclusion.include?("app/x.rb")).to be true
          expect(inclusion.include?("lib/x.rb")).to be true
          expect(inclusion.include?("spec/x_spec.rb")).to be false
        end
      end
    end
  end
end
