# frozen_string_literal: true

require "runtime_analysis/query/project"
require "runtime_analysis/query/tools/namespaces"

module RuntimeAnalysis
  module Query
    module Tools
      RSpec.describe Namespaces do
        let(:project) { Project.new("/proj") }

        it "takes the leading module of a namespaced class" do
          expect(described_class.of("Finance::Accounts", "/proj/app/finance/accounts.rb", project)).to eq "Finance"
          expect(described_class.of("Reporting::Formatters::Currency", "/proj/x.rb", project)).to eq "Reporting"
        end

        it "places a top-level class by its file, skipping the layer directory" do
          expect(described_class.of("Enrollment", "/proj/app/models/enrollment.rb", project)).to eq "enrollment"
          expect(described_class.of("Refund", "/proj/app/services/refund.rb", project)).to eq "refund"
          expect(described_class.of("Thing", "/proj/app/billing/thing.rb", project)).to eq "billing"
          expect(described_class.of("Thing", "/proj/lib/tax/thing.rb", project)).to eq "tax"
        end

        it "places a file named like a layer by its own name" do
          expect(described_class.of("Models", "/proj/app/models.rb", project)).to eq "models"
          expect(described_class.of("Jobs", "/proj/jobs.rb", project)).to eq "jobs"
        end

        it "places a top-level class outside app/ and lib/ by its path as it stands" do
          expect(described_class.of("Seeds", "/proj/seeds.rb", project)).to eq "seeds"
          expect(described_class.of("Thing", "/proj/engines/tax/thing.rb", project)).to eq "engines"
        end

        it "says in a sentence how it places a class, for a tool to print under its answer" do
          expect(described_class.rule).to start_with("a namespace is a class's leading module")
            .and end_with("the file's first path segment after app/<layer>/")
        end

        it "compares namespaces case-insensitively" do
          expect(described_class.same?("finance", "Finance")).to be true
          expect(described_class.same?("finance", "billing")).to be false
        end
      end
    end
  end
end
