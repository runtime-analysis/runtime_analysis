# frozen_string_literal: true

require "runtime_analysis/recording/raise_ids"

module RuntimeAnalysis
  module Recording
    RSpec.describe RaiseIds do
      describe ".of" do
        def ids(raised_at, missing)
          described_class.of(raised_at, missing) { |string| "id of #{string}" }
        end

        it "gives the file's id and the line, then the ids of the missing method and the class it was called on" do
          expect(ids(["/app/shop.rb", 4], %w[price Shop])).to eq ["id of /app/shop.rb", 4, "id of price", "id of Shop"]
        end

        it "puts -1 in every place when the run had no raise site and no missing method" do
          expect(ids(nil, nil)).to eq [-1, -1, -1, -1]
        end

        it "puts -1 for a line the run could not read, beside the file it could" do
          expect(ids(["/app/shop.rb", nil], nil)).to eq ["id of /app/shop.rb", -1, -1, -1]
        end

        it "puts -1 for the class when only the missing method's name is known" do
          expect(ids(nil, ["price", nil])).to eq [-1, -1, "id of price", -1]
        end
      end
    end
  end
end
