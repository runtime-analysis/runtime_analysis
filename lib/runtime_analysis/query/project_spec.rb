# frozen_string_literal: true

require "tmpdir"
require "runtime_analysis/query/project"

module RuntimeAnalysis
  module Query
    RSpec.describe Project do
      around do |example|
        Dir.mktmpdir do |dir|
          @dir = dir
          example.run
        end
      end

      subject(:project) { described_class.new(@dir) }

      it "is rooted at the working directory unless it is given a root, which may be relative to it" do
        expect(described_class.new.root).to eq Dir.pwd
        expect(described_class.new("lib").root).to eq File.join(Dir.pwd, "lib")
      end

      it "shows paths under the root relative to it and leaves others alone" do
        expect(project.relative("#{@dir}/app/models/book.rb")).to eq "app/models/book.rb"
        expect(project.relative("/elsewhere/x.rb")).to eq "/elsewhere/x.rb"
        expect(project.relative(nil)).to be_nil
      end

      it "takes a file ending _spec.rb or _test.rb for a spec, wherever it sits" do
        expect(%w[spec/a_spec.rb test/b_test.rb app/c.rb app/d_spec.rb.bak].map { |file| project.spec_file?(file) })
          .to eq [true, true, false, false]
      end

      it "reads what the project says of itself in its .ra.yml" do
        expect(project.config.boundaries).to eq []

        File.write(File.join(@dir, ".ra.yml"), "boundaries: [Gateway.run]\n")
        expect(project.config.boundaries).to eq ["Gateway.run"]
      end

      it "names the error of a .ra.yml that does not read" do
        File.write(File.join(@dir, ".ra.yml"), "boundaries: Gateway.run\n")

        expect { project.config }.to raise_error(described_class.unreadable_config, /\.ra\.yml:1: expected a list/)
      end

      it "reads a source line by file and line, stripped" do
        File.write(File.join(@dir, "a.rb"), "class A\n  def x = public_send(:y)  \nend\n")

        expect(project.source_line("a.rb", 2)).to eq "def x = public_send(:y)"
        expect(project.source_line("a.rb", 9)).to be_nil
        expect(project.source_line("a.rb", 0)).to be_nil
        expect(project.source_line("missing.rb", 1)).to be_nil
        expect(project.source_line("a.rb", nil)).to be_nil
      end
    end
  end
end
