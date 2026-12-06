# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"
require "runtime_analysis/query"
require "runtime_analysis/query/surfaces/crystallise/observed"
require "runtime_analysis/query/surfaces/crystallise/rbs_member"
require "support/synthetic_graph"
require "tmpdir"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        RSpec.describe RbsMember do
          around do |example|
            Dir.mktmpdir do |dir|
              @root = dir
              FileUtils.mkdir_p(File.join(dir, "app"))
              File.write(File.join(dir, "app/planner.rb"), source)
              example.run
            end
          end

          let(:source) do
            <<~RUBY
              module School
                class Planner
                  attr_writer :title

                  def initialize(title); end
                  def announce(text, lesson); end
                  def every(text, lesson = nil, *rest, last, key:, quiet: false, **options, &block); end
                  def nameless(text, *, **, &); end
                  def each_title; yield title; end
                  def titles(&block); end
                  def self.build(title); end

                  private

                  def secret(text); end
                end
              end
            RUBY
          end

          let(:calls) do
            [{ to: "School::Planner#initialize", args: %w[String], returns: "School::Planner" },
             { to: "School::Planner#announce", args: %w[String School::Lesson], returns: "String" },
             { to: "School::Planner#announce", args: %w[Symbol School::Lesson], returns: "NilClass" },
             { to: "School::Planner#every", args: %w[String School::Lesson], returns: "String" },
             { to: "School::Planner#nameless", args: %w[String], returns: "String" },
             { to: "School::Planner#each_title", args: [], returns: "School::Lesson" },
             { to: "School::Planner.build", args: %w[String], returns: "School::Planner" },
             { to: "School::Planner#secret", args: %w[String], returns: "Integer" },
             { to: "School::Planner#title=", args: %w[String], returns: "String" }]
          end

          let(:graph) do
            Index.synthetic.build(files: {}, calls: calls.map { |call| { from: "School::Desk#open", **call } })
          end

          def observed(identity)
            method = Index.static(Project.new(@root)).method(identity)
            definition = RubyParsing.tree_of(source.lines[method.line - 1]).statements.body.first
            Observed.new(method, RubyParsing.definition?(definition) ? definition : nil, graph, Index.shapes(graph))
          end

          def member(identity, lexical = Lexical.new([], [])) = described_class.new(observed(identity), lexical).to_s

          it "writes each parameter with the classes it was given, and what the method returned" do
            expect(member("School::Planner#announce"))
              .to eq "def announce: (String | Symbol text, School::Lesson lesson) -> String?"
          end

          it "names each class as it is written where the line goes" do
            inside = Lexical.new(["School::Planner", "School"], ["School::Lesson", "School::Planner"])

            expect(member("School::Planner#announce", inside))
              .to eq "def announce: (String | Symbol text, Lesson lesson) -> String?"
            expect(member("School::Planner.build", inside)).to eq "def self.build: (String title) -> Planner"
          end

          it "says initialize returns nothing" do
            expect(member("School::Planner#initialize")).to eq "def initialize: (String title) -> void"
          end

          it "writes every kind of parameter in its own form, with untyped where no run says" do
            expect(member("School::Planner#every")).to eq(
              "def every: (String text, ?School::Lesson lesson, *untyped rest, untyped last, key: untyped, " \
              "?quiet: untyped, **untyped options) ?{ (*untyped) -> untyped } -> String"
            )
          end

          it "writes a parameter with no name as its type alone" do
            expect(member("School::Planner#nameless"))
              .to eq "def nameless: (String text, *untyped, **untyped) ?{ (*untyped) -> untyped } -> String"
          end

          it "writes a block for a method that yields, and for one that names a block" do
            expect(member("School::Planner#each_title"))
              .to eq "def each_title: () ?{ (*untyped) -> untyped } -> School::Lesson"
            expect(member("School::Planner#titles")).to eq "def titles: () ?{ (*untyped) -> untyped } -> untyped"
          end

          it "writes the value a method an attr_writer made was given" do
            expect(member("School::Planner#title=")).to eq "def title=: (String value) -> String"
          end

          it "marks a private method and a class method" do
            expect(member("School::Planner#secret")).to eq "private def secret: (String text) -> Integer"
            expect(member("School::Planner.build")).to eq "def self.build: (String title) -> School::Planner"
          end
        end
      end
    end
  end
end
