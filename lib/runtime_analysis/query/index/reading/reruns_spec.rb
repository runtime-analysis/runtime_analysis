# frozen_string_literal: true

require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        RSpec.describe Reruns do
          def tree(uuid, entry_point: "spec/models/book_spec.rb:4", started_at: nil, tier: 4)
            Tree.new(uuid).tap do |tree|
              tree.entry_point = entry_point
              tree.run = Recording.run(pid: tree.pid, started_at: started_at, tier: tier) if started_at
            end
          end

          def kept(*trees)
            reruns = described_class.new(trees)
            trees.reject { |tree| reruns.superseded?(tree) }.map(&:uuid)
          end

          it "keeps an example only as the run that started last recorded it" do
            first = tree("1-1", started_at: "2026-10-01T09:00:00Z")
            again = tree("2-1", started_at: "2026-10-01T10:00:00Z")
            last = tree("3-1", started_at: "2026-10-01T11:00:00Z")

            expect(kept(first, last, again)).to eq ["3-1"]
          end

          it "keeps every tree one run recorded of an example" do
            once = tree("1-1", started_at: "2026-10-01T09:00:00Z")
            twice = tree("1-2", started_at: "2026-10-01T09:00:00Z")

            expect(kept(once, twice)).to eq %w[1-1 1-2]
          end

          it "keeps the examples a later run did not record" do
            other = tree("1-1", entry_point: "spec/models/shelf_spec.rb:9", started_at: "2026-10-01T09:00:00Z")
            later = tree("2-1", started_at: "2026-10-01T10:00:00Z")

            expect(kept(other, later)).to eq %w[1-1 2-1]
          end

          it "adds up the requests of two app runs" do
            first = tree("1-1", entry_point: "GET /books (BooksController#index)", started_at: "2026-10-01T09:00:00Z")
            again = tree("2-1", entry_point: "GET /books (BooksController#index)", started_at: "2026-10-01T10:00:00Z")

            expect(kept(first, again)).to eq %w[1-1 2-1]
          end

          it "adds up the trees nothing stamped" do
            first = tree("1-1", entry_point: nil, started_at: "2026-10-01T09:00:00Z")
            again = tree("2-1", entry_point: nil, started_at: "2026-10-01T10:00:00Z")

            expect(kept(first, again)).to eq %w[1-1 2-1]
          end

          it "keeps an example whose process left no manifest, and lets it replace none" do
            dated = tree("1-1", started_at: "2026-10-01T09:00:00Z")
            undated = tree("2-1")

            expect(kept(dated, undated)).to eq %w[1-1 2-1]
          end

          it "keeps an example whose manifest says no start, and lets it replace none" do
            dated = tree("1-1", started_at: "2026-10-01T09:00:00Z")
            blank = tree("2-1", started_at: "")

            expect(kept(blank, dated)).to eq %w[2-1 1-1]
          end

          it "lets no run at a lower tier stand in for one that recorded more" do
            full = tree("1-1", started_at: "2026-10-01T09:00:00Z", tier: 4)
            less = tree("2-1", started_at: "2026-10-01T10:00:00Z", tier: 3)

            expect(kept(full, less)).to eq %w[1-1 2-1]
          end

          it "lets a run at a higher tier replace one that recorded less" do
            less = tree("1-1", started_at: "2026-10-01T09:00:00Z", tier: 3)
            full = tree("2-1", started_at: "2026-10-01T10:00:00Z", tier: 4)

            expect(kept(less, full)).to eq ["2-1"]
          end

          it "reads a manifest that names no tier as the lowest" do
            untiered = tree("1-1", started_at: "2026-10-01T09:00:00Z", tier: nil)
            again = tree("2-1", started_at: "2026-10-01T10:00:00Z", tier: nil)
            tiered = tree("3-1", started_at: "2026-10-01T08:00:00Z", tier: 1)

            expect(kept(untiered, again, tiered)).to eq %w[2-1 3-1]
          end
        end
      end
    end
  end
end
