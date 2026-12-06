# frozen_string_literal: true

require "runtime_analysis/query/index/signatures/rbs/library"
require "tmpdir"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          RSpec.describe Library do
            def members_of(text) = described_class.declarations_in(text).last.first.members

            def environment_of(text)
              Dir.mktmpdir do |dir|
                File.write(File.join(dir, "shelf.rbs"), text)
                loader = described_class.loader(core_root: nil)
                loader.add(path: Pathname(dir))
                described_class.environment(loader)
              end
            end

            it "says where the signatures of Ruby's own classes are kept" do
              expect(described_class.core_root).to eq RBS::EnvironmentLoader::DEFAULT_CORE_ROOT.to_s
              expect(File.directory?(described_class.core_root)).to be true
            end

            it "makes a loader that reads Ruby's own signatures unless told otherwise" do
              expect(described_class.loader.core_root).to eq RBS::EnvironmentLoader::DEFAULT_CORE_ROOT
              expect(described_class.loader(core_root: nil).core_root).to be_nil
            end

            it "reads what a loader was pointed at, with each name written in full" do
              environment = environment_of("class Shelf\n  def top: () -> Shelf\nend\n")

              expect(environment.class_decls.keys.map(&:to_s)).to eq ["::Shelf"]
            end

            it "builds the methods of a class from its declarations" do
              environment = environment_of("class Shelf\n  def top: () -> Shelf\nend\n")
              builder = described_class.definition_builder(environment)

              expect(builder).to be_a(RBS::DefinitionBuilder)
              expect(builder.env).to be environment
            end

            it "reads the gems a project's lock file names" do
              Dir.mktmpdir do |dir|
                lock = Pathname(dir) / "rbs_collection.lock.yaml"
                read = described_class.lockfile(lock, { "path" => ".gem_rbs_collection", "gems" => [] })

                expect([read.lockfile_path, read.gems]).to eq [lock, {}]
              end
            end

            it "reads the declarations written in a text, and refuses a text that is not signatures" do
              declared = described_class.declarations_in("class Shelf\nend\n").last

              expect(declared.map { |each| each.name.to_s }).to eq ["Shelf"]
              expect { described_class.declarations_in("class Shelf\n  def\nend\n") }.to raise_error(RBS::ParsingError)
            end

            it "names each kind of member a class is declared with, and none for a kind the gem does not read" do
              members = members_of(<<~SIGNATURES)
                class Shelf
                  def top: () -> Shelf
                  attr_reader width: Integer
                  attr_writer depth: Integer
                  attr_accessor label: String
                  include Comparable
                  prepend Comparable
                  extend Comparable
                  alias first top
                  public
                end
              SIGNATURES

              expect(members.map { |member| described_class.kind(member) })
                .to eq [:method, :reader, :writer, :accessor, :include, :prepend, :extend, :alias, nil]
            end

            it "names each kind of type a signature is written with, and none for a kind the gem does not read" do
              written = "(self, instance, bool, nil, [String], { name: String }, ^() -> void, String, String?, " \
                        "String | Symbol, 1, shelf, singleton(String), untyped) -> void"
              method = members_of("class Shelf\n  def top: #{written}\nend\n").first
              types = method.overloads.first.method_type.type.required_positionals.map(&:type)

              expect(types.map { |type| described_class.kind(type) })
                .to eq [:self, :instance, :bool, :nil, :tuple, :record, :proc, :class_instance, :optional, :union,
                        :literal, :type_alias, :class_singleton, nil]
            end
          end
        end
      end
    end
  end
end
