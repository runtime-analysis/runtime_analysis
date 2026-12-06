# frozen_string_literal: true

require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        RSpec.describe Declared do
          around { |example| Dir.mktmpdir { |dir| (@dir = dir) && example.run } }

          def declare(pid, said)
            File.write(File.join(@dir, "declared.#{pid}.json"), said.instance_of?(String) ? said : said.to_json)
          end

          def runs(started)
            started.to_h { |pid, at| [pid, Recording.run(pid: pid, started_at: at)] }
          end

          def newest(started = {}) = described_class.newest(@dir, runs(started))

          it "is nothing when no run said what the app declares" do
            File.write(File.join(@dir, "run.7.json"), "{}")

            expect(newest).to be_nil
          end

          it "reads the routes, jobs, mailers, channels and hooks a booted app wrote" do
            declare(7, routes: [["GET", "/tills/:id", "admin/tills#show"], ["POST", "/tills", "admin/tills#create"]],
                       jobs: ["RenewalJob#perform"], mailers: ["TillMailer#opened"], channels: ["TillChannel#ring"],
                       hooks: [["Till#to_param", "ActiveRecord::Base#to_param"], ["Till#inspect", "Object#inspect"]])

            expect(newest.routes.map(&:to_a))
              .to eq [["GET", "/tills/:id", "admin/tills#show"], ["POST", "/tills", "admin/tills#create"]]
            expect(newest.routes.first).to have_attributes(verb: "GET", path: "/tills/:id", action: "admin/tills#show")
            expect(newest).to have_attributes(
              jobs: ["RenewalJob#perform"], mailers: ["TillMailer#opened"], channels: ["TillChannel#ring"],
              hooks: { "Till#to_param" => "ActiveRecord::Base#to_param", "Till#inspect" => "Object#inspect" }
            )
          end

          it "tells a kind the app could not list from one it listed as empty" do
            declare(7, routes: [], jobs: [])

            expect(newest).to have_attributes(routes: [], jobs: [], mailers: nil, channels: nil, hooks: {})
          end

          it "reads a kind written as null as one the app could not list" do
            declare(7, routes: nil, hooks: nil)

            expect(newest).to have_attributes(routes: nil, hooks: {})
          end

          it "reads what the run that started last declared, wherever its file sorts" do
            declare(7, jobs: ["Old#perform"])
            declare(8, jobs: ["New#perform"])
            declare(9, jobs: ["Older#perform"])

            expect(newest(7 => "2026-10-01T10:00:00Z", 8 => "2026-10-01T11:00:00Z", 9 => "2026-10-01T09:00:00Z").jobs)
              .to eq ["New#perform"]
          end

          it "reads the first file by name among runs that started together or left no manifest" do
            declare(8, jobs: ["Second#perform"])
            declare(7, jobs: ["First#perform"])
            declare(9, jobs: ["Third#perform"])

            expect(newest.jobs).to eq ["First#perform"]
            expect(newest(8 => "2026-10-01T10:00:00Z", 9 => "2026-10-01T10:00:00Z").jobs).to eq ["Second#perform"]
          end

          it "reads a file named for no process as one whose run left no manifest" do
            declare("old", jobs: ["RenewalJob#perform"])

            expect(newest(0 => "2026-10-01T10:00:00Z").jobs).to eq ["RenewalJob#perform"]
          end

          it "passes over a file that is not JSON, one that is no object and one that cannot be read" do
            declare(7, "{")
            declare(8, "[]")
            Dir.mkdir(File.join(@dir, "declared.9.json"))

            expect(newest).to be_nil

            declare(6, jobs: ["RenewalJob#perform"])
            expect(newest(7 => "2026-10-01T10:00:00Z").jobs).to eq ["RenewalJob#perform"]
          end
        end
      end
    end
  end
end
