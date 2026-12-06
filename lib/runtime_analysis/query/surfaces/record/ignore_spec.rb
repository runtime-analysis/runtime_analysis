# frozen_string_literal: true

require "tmpdir"
require "runtime_analysis/query/surfaces/record/ignore"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        RSpec.describe Ignore do
          around do |example|
            Dir.mktmpdir do |dir|
              @root = File.realpath(dir)
              example.run
            end
          end

          attr_reader :root

          let(:recording) { File.join(root, "tmp/runtime_analysis") }
          let(:exclude) { File.join(root, ".git/info/exclude") }

          subject(:ignore) { described_class.new(root, recording) }

          def git(*command)
            system("git", "-C", root, *command, out: Platform.discard, err: Platform.discard)
          end

          def status
            `git -C #{root} status --porcelain`
          end

          context "in a repository that does not ignore the recording" do
            before do
              git("init")
              FileUtils.mkdir_p(recording)
              File.write(File.join(recording, "run.1.json"), "{}")
            end

            it "has git ignore it on this machine, with no change git would show" do
              expect(status).not_to be_empty
              expect(ignore.call).to eq ".git/info/exclude"
              expect(File.read(exclude)).to end_with("/tmp/runtime_analysis/\n")
              expect(status).to be_empty
            end

            it "does that once" do
              2.times { ignore.call }

              expect(File.read(exclude).scan("/tmp/runtime_analysis/").size).to eq 1
            end

            it "adds its line straight after the ones already there" do
              File.write(exclude, "*.swp\n")
              ignore.call

              expect(File.read(exclude)).to eq "*.swp\n/tmp/runtime_analysis/\n"
            end

            it "keeps a last line that did not end" do
              File.write(exclude, "*.swp")
              ignore.call

              expect(File.read(exclude)).to eq "*.swp\n/tmp/runtime_analysis/\n"
            end
          end

          context "in a repository that already ignores it" do
            before do
              git("init")
              File.write(File.join(root, ".gitignore"), "/tmp/\n")
            end

            it "changes nothing" do
              before = File.read(exclude)

              expect(ignore.call).to be_nil
              expect(File.read(exclude)).to eq before
            end
          end

          context "in a repository that ignores the files of a recording by their name" do
            before do
              git("init")
              File.write(File.join(root, ".gitignore"), "*.json\n")
            end

            it "changes nothing" do
              expect { ignore.call }.not_to(change { File.read(exclude) })
            end
          end

          context "when the project is one directory of a repository, and the recording is in another" do
            let(:project) { File.join(root, "shop") }
            let(:recording) { File.join(root, "recordings/shop") }

            before do
              git("init")
              FileUtils.mkdir_p(project)
            end

            it "changes nothing, since the line would be read from the repository's root" do
              expect(described_class.new(project, recording).call).to be_nil
              expect(File.read(exclude)).not_to include("recordings")
            end
          end

          context "when the recording is kept outside the project" do
            let(:recording) { File.join(Dir.tmpdir, "elsewhere") }

            before { git("init") }

            it "changes nothing" do
              expect(ignore.call).to be_nil
            end
          end

          it "starts the exclude file in a repository that has none" do
            shown = Struct.new(:exitstatus).new(1)
            git = ->(*command) { [command.include?("rev-parse") ? ".git/info/exclude\n" : "", shown] }

            expect(described_class.new(root, recording, capture: git).call).to eq ".git/info/exclude"
            expect(File.read(exclude)).to eq "/tmp/runtime_analysis/\n"
          end

          it "does nothing in a directory git does not track" do
            expect(ignore.call).to be_nil
            expect(Dir.children(root)).to be_empty
          end

          it "does nothing where there is no git" do
            missing = ->(*) { raise Errors.missing_file, "git" }

            expect(described_class.new(root, recording, capture: missing).call).to be_nil
          end
        end
      end
    end
  end
end
