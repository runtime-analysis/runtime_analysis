# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "runtime_analysis/query"
require "support/stubbed_project"
require "support/written_project"

module RuntimeAnalysis
  module Query
    module Tools
      RSpec.describe VerifyMock, mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::VerifyMock*
        RuntimeAnalysis::Query::Tools::Base*
        RuntimeAnalysis::Query::Tools::Stubs*
      ] do
        let(:graph) { Index.load(RecordedFixture.dir) }

        subject(:doc) { described_class.new(graph, project: Project.new(StubbedProject.root)).call(spec: "spec") }

        it "flags the stub whose elements the real method never returned" do
          finding = doc.findings.find { |f| f.message.include?("unlocked_for") }

          expect(finding.severity).to eq :error
          expect(finding.location.to_s).to eq "spec/models/enrollment_spec.rb:4"
          expect(finding.detail).to eq [
            "your stub returns [:geometry] Array<Symbol>",
            "the real one returns an Array whose elements receive #unlocked?, #title",
            "from 1 spec example and 3 app runs",
            "a Symbol was never seen answering any of them"
          ]
          expect(finding.fix).to eq "return an Array of Fx::Book, as the real method did"
        end

        it "accepts stubs that match the observed return, including nil where nil was seen" do
          expect(doc.findings.map(&:message))
            .not_to include(a_string_including("unlocked?"), a_string_including("title"),
                            a_string_including("next_after"))
        end

        it "marks a stub of a method that never ran as unverified" do
          finding = doc.findings.find { |f| f.message.include?("legacy_totals") }
          expect(finding.severity).to eq :info
          expect(finding.location.to_s).to eq "spec/models/enrollment_spec.rb:6"
        end

        it "checks the specs under spec/ unless it is told where to look" do
          everything = described_class.new(graph, project: Project.new(StubbedProject.root)).call

          expect([everything.title, everything.summary]).to eq ["verify_mock spec", doc.summary]
        end

        it "summarises and reports errors for the exit code" do
          expect(doc.summary).to eq "5 stubs \u00b7 1 false positive \u00b7 1 unverified"
          expect(doc).to be_errors
        end
      end

      RSpec.describe VerifyMock, "over stubs written other ways", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::VerifyMock*
        RuntimeAnalysis::Query::Tools::Base*
        RuntimeAnalysis::Query::Tools::Stubs*
      ] do
        let(:spec) do
          <<~RUBY
            RSpec.describe Fx::Scheduler do
              before do
                report = instance_double(Fx::Report)
                allow(report).to receive(:legacy_totals).and_return(0)
              end

              it "advances" do
                allow(Fx::Curriculum).to receive(:for).and_return(nil)
                curriculum = class_double(Fx::Curriculum, for: [])
                gateway = double("gateway", charge: 1)
                allow(gateway).to receive(:refund).and_return(2)
                allow(curricula.fetch("maths (year 1")).to receive(:next_after).and_return(3)
                report = instance_double(Fx::Report, summary_line: 3)
                allow(report).to receive(:summary_line)
                allow(report).to receive(:summary_line).and_return(build_line)
                enrollment = instance_double(Fx::Enrollment, curriculum: :none)
                allow.to receive(:weeks).and_return(1)
              end
            end
          RUBY
        end
        let(:root) do
          WrittenProject.root("app/fx.rb" => RecordedFixture.source, "spec/models/scheduler_spec.rb" => spec)
        end
        let(:graph) { Index.load(RecordedFixture.dir) }

        subject(:doc) { described_class.new(graph, project: Project.new(root)).call(spec: "spec/models/") }

        def finding_at(line) = doc.findings.find { |finding| finding.location.line == line }

        it "resolves a double bound to a local outside any example" do
          expect(finding_at(4).message).to eq "stub Fx::Report#legacy_totals is unverified: the real method never ran"
        end

        it "checks a stub on the class itself, or on a class double, against the class method" do
          expect([finding_at(8), finding_at(9)].map(&:message))
            .to all(eq("stub Fx::Curriculum.for is a false positive"))
          expect(finding_at(9).detail).to eq ["your stub returns [] Array", "the real one returns Fx::Curriculum",
                                              "from 0 spec examples and 0 app runs and 1 call tree with no entry point"]
          expect(finding_at(9).fix).to eq "return Fx::Curriculum, as the real method did"
        end

        it "says what the real return went on to receive when it is not a collection" do
          expect(finding_at(16).detail).to eq [
            "your stub returns :none Symbol",
            "the real one returns Fx::Curriculum, which receives #unlocked_for, #books, #eligible?, #next_after",
            "from 1 spec example and 8 app runs"
          ]
        end

        it "passes over a stub it cannot tie to a class, and one still being written" do
          expect(doc.summary).to start_with("7 stubs")
          expect(doc.findings.map(&:message)).not_to include(a_string_matching(/charge|refund|next_after|weeks/))
        end

        it "accepts a stub that returns nothing, or something that is not a literal" do
          expect(doc.findings.map { |finding| finding.location.line }).to eq [4, 8, 9, 13, 16]
        end
      end

      RSpec.describe VerifyMock, "over a method that returned a collection only some of the time",
                     mutant_expression: %w[
                       RuntimeAnalysis::Query::Tools::VerifyMock*
                       RuntimeAnalysis::Query::Tools::Base*
                       RuntimeAnalysis::Query::Tools::Stubs*
                     ] do
        let(:rows) do
          <<~ROWS
            [0,0,"app/shelf.rb"]
            [0,1,"Shelf"]
            [0,2,"books"]
            [0,3,"Book"]
            [0,4,"title"]
            [0,5,"NilClass"]
            [0,6,"Array"]
            [0,7,"(main)"]
            [0,8,"stack"]
            [0,9,"Basket"]
            [0,10,"bin/shop"]
            [5,1,10]
            [1,1,1,0,30,7,false,7,0,30,1,false,2,0,2,1,0]
            [2,1,1,5,0,0]
            [1,1,2,0,31,7,false,7,0,31,1,false,2,0,2,1,0]
            [2,1,2,5,0,0]
            [1,1,3,0,32,7,false,7,0,32,1,false,2,0,2,1,0]
            [2,1,3,6,500,1,3,601]
            [1,1,4,0,33,7,false,7,0,33,3,false,4,0,9,3,0,601]
            [2,1,4,5,0,0]
            [1,1,5,0,34,7,false,7,0,34,1,false,8,0,5,1,0]
            [2,1,5,9,510,1,3,611]
            [1,1,6,0,35,7,false,7,0,35,3,false,4,0,9,3,0,611]
            [2,1,6,5,0,0]
            [0,11,"pile"]
            [0,12,"Magazine"]
            [0,13,"RuntimeError"]
            [1,1,7,0,36,7,false,7,0,36,1,false,11,0,4,1,0]
            [2,1,7,9,520,1,12,621]
            [1,1,8,0,37,7,false,7,0,37,12,false,4,0,12,3,0,621]
            [2,1,8,5,0,0]
            [1,1,9,0,38,7,false,7,0,38,1,false,11,0,4,1,0]
            [2,1,9,6,530,1,3,631]
            [1,1,10,0,39,7,false,7,0,39,3,false,4,0,9,3,0,631]
            [2,1,10,5,0,0]
            [1,1,11,0,40,7,false,7,0,40,1,false,11,0,4,1,0]
            [2,1,11,6,540,1,3,641]
            [1,1,12,0,41,7,false,7,0,41,3,false,4,0,9,3,0,641]
            [2,1,12,5,0,0]
            [1,1,13,0,42,7,false,7,0,42,1,false,11,0,4,1,0]
            [4,1,13,13,-1,-1,-1,-1]
          ROWS
        end
        let(:spec) do
          <<~RUBY
            RSpec.describe Shelf do
              let(:shelf) { instance_double(Shelf) }

              it "lists" do
                allow(shelf).to receive(:books).and_return([:maths])
                allow(shelf).to receive(:stack).and_return(1..2)
                allow(shelf).to receive(:pile).and_return([:maths])
                allow_any_instance_of(Shelf).to receive(:books).and_return(:none)
                expect_any_instance_of(Shelf).to receive(:stack).and_return(:none)
              end
            end
          RUBY
        end
        let(:root) do
          WrittenProject.root("spec/shelf_spec.rb" => spec, "recording/query_parameters.json.1.1.0" => rows)
        end
        let(:graph) { Index.load(File.join(root, "recording")) }

        subject(:doc) { described_class.new(graph, project: Project.new(root)).call(spec: "spec") }

        def finding_at(line) = doc.findings.find { |finding| finding.location.line == line }

        it "names the class that held the elements, apart from the nil it also returned" do
          expect(finding_at(5).detail).to eq [
            "your stub returns [:maths] Array<Symbol>",
            "the real one returns NilClass 2 \u00b7 Array 1, and the elements of the Array receive #title",
            "from 0 spec examples and 1 app run",
            "a Symbol was never seen answering any of them"
          ]
          expect(finding_at(5).fix).to eq "return an Array of Book, as the real method did"
        end

        it "names every class that held the elements, the one that did so most often first, and every class held" do
          expect(finding_at(7).detail[1])
            .to eq "the real one returns Array 2 · Basket 1, and the elements of the Array or Basket receive #title"
          expect(finding_at(7).fix).to eq "return an Array or a Basket of Magazine or Book, as the real method did"
        end

        it "checks a stub of any instance of a class against the instance method" do
          expect(finding_at(8).message).to eq "stub Shelf#books is a false positive"
          expect(finding_at(9).message).to eq "stub Shelf#stack is a false positive"
        end

        it "gives a collection of the app's own the article its name takes" do
          expect(finding_at(6).detail[1]).to eq "the real one returns a Basket whose elements receive #title"
          expect(finding_at(6).fix).to eq "return a Basket of Book, as the real method did"
        end
      end

      RSpec.describe VerifyMock, "over stubs still being typed", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::VerifyMock*
        RuntimeAnalysis::Query::Tools::Base*
        RuntimeAnalysis::Query::Tools::Stubs*
      ] do
        let(:spec) do
          <<~RUBY
            RSpec.describe Fx::Scheduler do
              it "advances" do
                allow(Fx::).to receive(:for).and_return(nil)
                report = instance_double(Fx::)
                allow(report).to receive(:legacy_totals).and_return(0)
                allow(Fx::Curriculum).to receive(:for).and_return(Fx::.new)
                written = instance_double(Fx::Report)
                allow(written).to receive(:legacy_totals).and_return(0)
              end
            end
          RUBY
        end
        let(:root) do
          WrittenProject.root("app/fx.rb" => RecordedFixture.source, "spec/models/scheduler_spec.rb" => spec)
        end
        let(:graph) { Index.load(RecordedFixture.dir) }

        subject(:doc) { described_class.new(graph, project: Project.new(root)).call(spec: "spec/models/") }

        it "passes over a stub on a constant that is half typed, and checks the ones that are written" do
          expect(doc.findings.map { |finding| [finding.location.line, finding.message] }).to eq [
            [8, "stub Fx::Report#legacy_totals is unverified: the real method never ran"]
          ]
        end
      end

      RSpec.describe VerifyMock, "finding the class behind a double held in a local", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::VerifyMock*
        RuntimeAnalysis::Query::Tools::Base*
        RuntimeAnalysis::Query::Tools::Stubs*
      ] do
        let(:spec) do
          <<~RUBY
            RSpec.describe Fx::Scheduler do
              it "reports" do
                report = instance_double(Fx::Report)
              end

              before do
                allow(ledger).to receive(:legacy_totals).and_return(4)
              end

              it "advances" do
                allow(report).to receive(:legacy_totals).and_return(0)
                book = instance_double(Fx::Curriculum)
                book = instance_double(Fx::Report)
                allow(book).to receive(:legacy_totals).and_return(1)
                line = instance_double(Fx::Report); allow(line).to receive(:legacy_totals).and_return(2)
              end
            end
          RUBY
        end
        let(:elsewhere) do
          "RSpec.describe Fx::Report do\n  it { allow(S).to receive(:legacy_totals).and_return(3) }\nend\n"
        end
        let(:root) do
          WrittenProject.root("app/fx.rb" => RecordedFixture.source, "spec/models/scheduler_spec.rb" => spec,
                              "spec/services/report_spec.rb" => elsewhere)
        end
        let(:graph) { Index.load(RecordedFixture.dir) }
        let(:tool) { described_class.new(graph, project: Project.new(root)) }

        def checked(under) = tool.call(spec: under).findings.map { |finding| [finding.location.line, finding.message] }

        it "reads the stub's own example, if it is in one, for the nearest assignment before it or on its line" do
          unverified = "stub Fx::Report#legacy_totals is unverified: the real method never ran"

          expect(checked("spec/models")).to eq [[14, unverified], [15, unverified]]
        end

        it "checks only the stubs under the path it was given" do
          expect(checked("spec/services")).to eq [[2, "stub S.legacy_totals is unverified: the real method never ran"]]
        end
      end

      RSpec.describe VerifyMock, "weighing what a stub returns against what was recorded", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::VerifyMock*
        RuntimeAnalysis::Query::Tools::Base*
        RuntimeAnalysis::Query::Tools::Stubs*
      ] do
        let(:spec) do
          <<~RUBY
            RSpec.describe Fx::Scheduler do
              it "matches" do
                curriculum = instance_double(Fx::Curriculum)
                allow(curriculum).to receive(:unlocked_for).and_return([Fx::Book.new("Algebra", weeks: 1)])
                allow(curriculum).to receive(:unlocked_for).and_return([Book.new("Algebra", weeks: 1)])
                allow(curriculum).to receive(:unlocked_for).and_return([build_book])
                allow(curriculum).to receive(:unlocked_for).and_return([])
                allow(curriculum).to receive(:archived_books).and_return([:anything])
                enrollment = instance_double(Fx::Enrollment)
                allow(enrollment).to receive(:curriculum).and_return(Curriculum.new([]))
              end

              it "does not match" do
                curriculum = instance_double(Fx::Curriculum)
                allow(curriculum).to receive(:unlocked_for).and_return([Fx::Book.new("Algebra", weeks: 1), :geometry])
                allow(curriculum).to receive(:unlocked_for).and_return([:geometry, 1])
                enrollment = instance_double(Fx::Enrollment)
                allow(enrollment).to receive(:unlock_next).and_return([:geometry])
                allow(enrollment).to receive(:unlock_next).and_return(:none)
                book = instance_double(Fx::Book)
                allow(book).to receive(:unlocked?).and_return(:yes)
                allow(curriculum).to receive(:unlocked_for).and_return(:none)
              end
            end
          RUBY
        end
        let(:root) do
          WrittenProject.root("app/fx.rb" => RecordedFixture.source, "spec/models/scheduler_spec.rb" => spec)
        end
        let(:graph) { Index.load(RecordedFixture.dir) }

        subject(:doc) { described_class.new(graph, project: Project.new(root)).call(spec: "spec") }

        def finding_at(line) = doc.findings.find { |finding| finding.location.line == line }

        it "accepts a list of what the real list held, however the class is written, or of nothing it can name" do
          expect((4..7).map { |line| finding_at(line) }).to all(be_nil)
        end

        it "accepts any list where the real one was never seen holding anything" do
          expect(finding_at(8)).to be_nil
        end

        it "accepts the class the real method returned when the stub leaves its namespace off" do
          expect(finding_at(10)).to be_nil
        end

        it "flags a list when any one of its elements is of a class the real list never held" do
          expect(doc.findings.map { |finding| finding.location.line }).to eq [15, 16, 18, 19, 21, 22]
        end

        it "names each class in the stub's list that was never seen, with the article its name takes" do
          expect(finding_at(16).detail).to eq [
            "your stub returns [:geometry, 1] Array<Symbol, Integer>",
            "the real one returns an Array whose elements receive #unlocked?, #title",
            "from 1 spec example and 3 app runs",
            "a Symbol or an Integer was never seen answering any of them"
          ]
        end

        it "leaves a class the real list did hold out of the ones it says were never seen" do
          expect(finding_at(15).detail).to eq [
            "your stub returns [Fx::Book.new(\"Algebra\", weeks: 1), :geometry] Array<Fx::Book, Symbol>",
            "the real one returns an Array whose elements receive #unlocked?, #title",
            "from 1 spec example and 3 app runs",
            "a Symbol was never seen answering any of them"
          ]
        end

        it "has no elements to name when the stub returns no list" do
          expect(finding_at(22).detail).to eq [
            "your stub returns :none Symbol",
            "the real one returns an Array whose elements receive #unlocked?, #title",
            "from 1 spec example and 3 app runs"
          ]
        end

        it "says no more than the class of a real list whose elements were sent nothing" do
          expect([finding_at(18), finding_at(19)].map(&:detail)).to eq [
            ["your stub returns [:geometry] Array<Symbol>", "the real one returns Array",
             "from 1 spec example and 3 app runs"],
            ["your stub returns :none Symbol", "the real one returns Array", "from 1 spec example and 3 app runs"]
          ]
          expect(finding_at(19).fix).to eq "return Array, as the real method did"
        end

        it "offers every class the real method returned" do
          expect(finding_at(21).fix).to eq "return TrueClass or FalseClass, as the real method did"
        end
      end
    end
  end
end
