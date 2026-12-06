# frozen_string_literal: true

require "support/held_models"
require "rake"

module RuntimeAnalysis
  module Host
    RSpec.describe JobRunners do
      include_context "with models recorded in a held request"

      let(:mechanism) { :native }
      let(:models) do
        { "renewal_job" => <<~RUBY }
          class RenewalJob
            def initialize(label) = @label = label
            def perform_now = [label.strip, RuntimeAnalysis.entry_point]
            def label = @label
          end
        RUBY
      end

      def failure
        yield
        nil
      rescue NoMethodError => e
        e
      end

      def told_of(error)
        [].tap { |origins| RuntimeAnalysis.reported(error) { |origin| origins << origin } }
      end

      describe "a job Active Job performs" do
        let(:job) { fx[:RenewalJob].tap { |job| described_class.active_job(job) } }

        it "names the job for its class while it performs, and hands back what it returns" do
          expect(job.new(" due ").perform_now).to eq ["due", "#{space}::RenewalJob#perform"]
        end

        it "names a job by its class's name, where that is not how the class prints" do
          job.define_singleton_method(:name) { "NamedJob" }

          expect(job.new(" due ").perform_now.last).to eq "NamedJob#perform"
        end

        it "keeps a job that raised, with the tracker as the signal and nothing reported yet" do
          failure { job.new(nil).perform_now }

          expect(Trace.stats[:kept]).to eq 1
        end

        it "gives a tracker told after the job has ended where its nil came from" do
          error = failure { job.new(nil).perform_now }

          expect(told_of(error)).to contain_exactly(
            a_hash_including(called: "strip", returned_by: "#{space}::RenewalJob#label",
                             request: "#{space}::RenewalJob#perform")
          )
        end

        it "keeps nothing of a job that ended well" do
          job.new(" due ").perform_now

          expect(Trace.stats[:kept]).to eq 0
        end
      end

      describe "installing" do
        let(:rake) { Rake::Application.new }

        def task(name, &block)
          described_class.rake_task.define_task(name, &block).tap { |defined| defined.application = rake }
        end

        it "makes each rake task a job, which is kept when it raises" do
          described_class.install
          failure { task("renewals:send") { fx[:RenewalJob].new(nil).perform_now }.execute }

          expect(Trace.stats[:kept]).to eq 1
        end

        it "leaves a task's method public" do
          described_class.install

          expect(described_class.rake_task.public_method_defined?(:execute)).to be true
        end

        it "does nothing in a process that has not loaded rake" do
          hide_const("Rake::Task")

          expect(described_class.install).to be_nil
        end

        it "names the class of a rake task, and nothing where rake is not loaded" do
          expect(described_class.rake_task).to be Rake::Task

          hide_const("Rake::Task")

          expect(described_class.rake_task).to be_nil
        end
      end
    end
  end
end
