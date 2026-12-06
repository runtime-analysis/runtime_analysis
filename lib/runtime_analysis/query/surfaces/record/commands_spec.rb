# frozen_string_literal: true

require "tmpdir"
require "runtime_analysis/query/surfaces/record/commands"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        RSpec.describe Commands do
          around do |example|
            Dir.mktmpdir do |dir|
              @file = File.join(dir, "runtime_analysis/commands.json")
              example.run
            end
          end

          attr_reader :file

          subject(:commands) { described_class.new(file, "/work/shop") }

          it "has no command for a project it has not been told about" do
            expect(commands["test"]).to be_nil
          end

          it "keeps a command for the next run, in a file it makes" do
            commands["test"] = "bundle exec rspec"

            expect(described_class.new(file, "/work/shop")["test"]).to eq "bundle exec rspec"
          end

          it "keeps each project's commands apart, and each name's" do
            commands["test"] = "bundle exec rspec"
            commands["dev"] = "bin/dev"
            described_class.new(file, "/work/blog")["test"] = "bin/rails test"

            expect(JSON.parse(File.read(file))).to eq(
              "/work/shop" => { "test" => "bundle exec rspec", "dev" => "bin/dev" },
              "/work/blog" => { "test" => "bin/rails test" }
            )
          end

          it "starts again from a file it cannot read" do
            FileUtils.mkdir_p(File.dirname(file))
            File.write(file, "{ half")

            expect(commands["test"]).to be_nil
          end

          it "is kept beside the licence, outside any project" do
            expect(described_class.file("XDG_CONFIG_HOME" => "/home/dev/.config"))
              .to eq "/home/dev/.config/runtime_analysis/commands.json"
          end

          it "is under .config in the user's home when the shell names no other place" do
            expect(described_class.file({})).to eq File.join(Dir.home, ".config/runtime_analysis/commands.json")
          end
        end
      end
    end
  end
end
