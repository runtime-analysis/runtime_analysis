# frozen_string_literal: true

require "runtime_analysis/query/index/signatures"
require "tmpdir"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        RSpec.describe Sources do
          around do |example|
            Dir.mktmpdir do |dir|
              @root = dir
              example.run
            end
          end

          subject(:sources) { described_class.new(@root) }

          def write(path, text)
            file = File.join(@root, path)
            FileUtils.mkdir_p(File.dirname(file))
            File.write(file, text)
            File.utime(Time.now, Time.now + (@writes = @writes.to_i + 1), file)
          end

          before do
            write("app/models/lesson.rb", <<~RUBY)
              class Lesson < ApplicationRecord
                sig { returns(Teacher) }
                def teacher = Teacher.new
              end
            RUBY
            write("app/models/school/teacher.rb", "module School\n  class Teacher\n  end\nend\n")
            write("sorbet/rbi/dsl/lesson.rbi", <<~RUBY)
              class Lesson
                sig { returns(::String) }
                def title; end
              end
            RUBY
            write("sorbet/rbi/gems/activerecord.rbi", <<~RUBY)
              class ApplicationRecord < ActiveRecord::Base; end
              class ActiveRecord::Base
                sig { returns(T::Boolean) }
                def save; end
              end
            RUBY
          end

          it "reads the sigs in the app's own source and in its RBI files as one table" do
            expect(sources.signatures.returns("Lesson", "title")).to eq ["String"]
            expect(sources.signatures.returns("Lesson", "save")).to eq ["bool"]
            expect(sources.signatures.returns("String", "downcase")).to eq ["String"]
          end

          it "settles a class name against the classes every file declares" do
            write("app/models/school/lesson.rb", <<~RUBY)
              module School
                class Lesson
                  sig { returns(Teacher) }
                  def teacher = Teacher.new
                end
              end
            RUBY

            expect(sources.signatures.returns("School::Lesson", "teacher")).to eq ["School::Teacher"]
            expect(sources.signatures.returns("Lesson", "teacher")).to eq ["Teacher"]
          end

          context "with RBS files as well" do
            before do
              write("sig/school.rbs", <<~RBS)
                class Lesson
                end

                module School
                  class Teacher
                    def name: () -> String
                    def lessons: () -> Array[::Lesson]
                  end
                end
              RBS
              write("app/models/school/room.rb", <<~RUBY)
                module School
                  class Room
                    sig { returns(Teacher) }
                    def teacher; end
                  end
                end
              RUBY
            end

            it "reads them into the same table" do
              expect(sources.signatures.returns("School::Teacher", "lessons")).to eq [["Array", ["Lesson"]]]
              expect(sources.declarations.returns("School::Teacher", "name")).to eq ["String"]
            end

            it "settles a name a sig writes against the classes the RBS declares" do
              write("app/models/school/teacher.rb", "# declared in sig/ alone\n")

              expect(sources.signatures.returns("School::Room", "teacher")).to eq ["School::Teacher"]
            end

            it "reads the RBS again only when one of its files has changed" do
              allow(Rbs).to receive(:read).and_call_original
              sources.signatures
              sources.reread
              sources.signatures

              expect(Rbs).to have_received(:read).once

              write("sig/school.rbs", "class Lesson\n  def title: () -> Symbol\nend\n")
              sources.reread

              expect(sources.signatures.returns("School::Teacher", "name")).to be_nil
              expect(Rbs).to have_received(:read).twice
            end
          end

          it "leaves specs out" do
            write("app/models/lesson_spec.rb", "class Lesson\n  sig { returns(Integer) }\n  def pages = 1\nend\n")
            write("lib/lesson_test.rb", "class Lesson\n  sig { returns(Integer) }\n  def words = 1\nend\n")

            expect(sources.signatures.returns("Lesson", "pages")).to be_nil
            expect(sources.signatures.returns("Lesson", "words")).to be_nil
          end

          it "settles a class name against the classes Ruby itself has" do
            write("lib/file.rb", "class File\n  sig { returns(Stat) }\n  def details; end\nend\n")

            expect(sources.signatures.returns("File", "details")).to eq ["File::Stat"]
          end

          it "keeps what ActiveSupport adds out of the project's own declarations" do
            expect(sources.signatures.returns("String", "squish")).to eq ["String"]
            expect(sources.declarations.returns("String", "squish")).to be_nil
          end

          it "reads a file again when its size changed and its time did not" do
            file = File.join(@root, "sorbet/rbi/dsl/lesson.rbi")
            written = File.mtime(file)
            sources.signatures
            File.write(file, "class Lesson\n  sig { returns(::Integer) }\n  def title; end\nend\n")
            File.utime(written, written, file)
            sources.reread

            expect(sources.signatures.returns("Lesson", "title")).to eq ["Integer"]
          end

          it "keeps what it read until it is told a file changed" do
            before = sources.signatures
            write("sorbet/rbi/dsl/lesson.rbi", "class Lesson\n  sig { returns(::Symbol) }\n  def title; end\nend\n")

            expect(sources.signatures).to equal before

            sources.reread

            expect(sources.signatures.returns("Lesson", "title")).to eq ["Symbol"]
          end

          it "reads a file again only when it has changed" do
            allow(Sorbet).to receive(:read).and_call_original
            sources.signatures
            write("app/models/lesson.rb", "class Lesson\nend\n")
            sources.reread
            sources.signatures

            expect(Sorbet).to have_received(:read).exactly(5).times
          end

          it "reads the rest when one file cannot be read" do
            write("app/models/locked.rb", "class Locked\n  sig { returns(String) }\n  def title; end\nend\n")
            File.chmod(0o000, File.join(@root, "app/models/locked.rb"))

            expect(sources.signatures.returns("Locked", "title")).to be_nil
            expect(sources.signatures.returns("Lesson", "title")).to eq ["String"]
          end

          it "forgets a file that is gone" do
            sources.signatures
            File.delete(File.join(@root, "sorbet/rbi/dsl/lesson.rbi"))
            sources.reread

            expect(sources.signatures.returns("Lesson", "title")).to be_nil
          end

          it "has only the core signatures for a project that declares nothing" do
            nowhere = described_class.new(File.join(@root, "nowhere"))

            expect(nowhere.signatures.returns("String", "upcase")).to eq ["String"]
          end
        end
      end
    end
  end
end
