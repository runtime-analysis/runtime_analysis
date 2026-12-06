# frozen_string_literal: true

require "support/held_models"
require "rake"

module RuntimeAnalysis
  module Host
    RSpec.describe JobRunners, mutant_expression: "RuntimeAnalysis::Host::JobRunners::RakeTask*" do
      include_context "with models recorded in a held request"

      let(:mechanism) { :native }
      let(:models) { { "importer" => "class Importer\n  def run(row) = row.strip\nend\n" } }
      let(:rake) { Rake.with_application(&:itself) }
      let(:importer) { fx[:Importer].new }

      before { JobRunners.install }

      def task(name, *arguments, &block)
        JobRunners.rake_task.define_task(name, *arguments, &block).tap { |defined| defined.application = rake }
      end

      def failure(task)
        task.execute
        nil
      rescue NoMethodError => e
        e
      end

      def told_of(error)
        [].tap { |origins| RuntimeAnalysis.reported(error) { |origin| origins << origin } }
      end

      it "keeps a task that raised, with the tracker as the signal and nothing reported yet" do
        failure(task("imports:rows") { importer.run(nil) })

        expect(Trace.stats[:kept]).to eq 1
      end

      it "gives a tracker told after the task where its nil came from" do
        error = failure(task("imports:late") { importer.run(nil) })

        expect(Trace.nil_origin(error)).to be_nil
        expect(told_of(error)).to contain_exactly(
          a_hash_including(called: "strip", raised_in: "#{space}::Importer#run", request: "rake imports:late")
        )
      end

      it "hands the task the arguments it was run with" do
        seen = []
        task("imports:named", [:file]) { |_task, given| seen << given[:file] }.invoke("rows.csv")

        expect(seen).to eq ["rows.csv"]
      end

      it "keeps nothing of a task that ran to its end" do
        task("imports:fine") { importer.run(" x ") }.execute

        expect(Trace.stats[:kept]).to eq 0
      end

      it "remembers nothing of an error that is not a call on nil" do
        error = begin
          task("imports:other") { importer.run(" x ").then { raise KeyError, "no" } }.execute
        rescue KeyError => e
          e
        end

        expect(told_of(error)).to be_empty
        expect(Trace.stats[:kept]).to eq 1
      end
    end
  end
end
