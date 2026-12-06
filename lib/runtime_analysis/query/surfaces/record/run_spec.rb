# frozen_string_literal: true

require "tmpdir"
require "runtime_analysis/query/surfaces/record/run"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        RSpec.describe Run do
          around do |example|
            Dir.mktmpdir do |dir|
              @root = dir
              example.run
            end
          end

          attr_reader :root

          it "runs a line through the shell with the variables given, and gives its exit status" do
            expect(described_class.call({ "RA_SPEC_STATUS" => "3" }, "exit $RA_SPEC_STATUS", chdir: root)).to eq 3
          end

          it "runs it in the directory given" do
            described_class.call({}, "touch here", chdir: root)

            expect(File.exist?(File.join(root, "here"))).to be true
          end

          it "gives a command that a signal ended the status a shell would" do
            expect(described_class.call({}, "kill -TERM $$", chdir: root)).to eq 128 + Signal.list.fetch("TERM")
          end

          it "waits for its own command, still stopping after Ctrl-C, and no other" do
            waits = [-> { raise Interrupt }, -> { [1, instance_double(Platform.exit_status, exitstatus: 0)] }]
            allow(Process).to receive(:spawn).and_return(1)
            allow(Process).to receive(:wait2).with(1) { waits.shift.call }
            status = nil

            expect { status = described_class.call({}, "bin/rails server", chdir: root) }.not_to raise_error
            expect(status).to eq 0
          end

          it "says so when the command is not there to run" do
            expect { described_class.call({}, "ra-spec-no-such-command", chdir: root) }
              .to raise_error(ArgumentError, /ra-spec-no-such-command/)
          end
        end
      end
    end
  end
end
