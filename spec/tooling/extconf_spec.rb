# frozen_string_literal: true

require "tmpdir"

RSpec.describe "ext/runtime_analysis/extconf.rb" do
  extconf = File.expand_path("../../ext/runtime_analysis/extconf.rb", __dir__)

  describe "on a Ruby that is not CRuby" do
    def makefile_written_by(extconf)
      Dir.mktmpdir do |dir|
        Dir.chdir(dir) { load extconf }
        File.read(File.join(dir, "Makefile"))
      end
    end

    before { stub_const("RUBY_ENGINE", "jruby") }

    it "writes a Makefile whose targets RubyGems can run, and which builds nothing" do
      expect(makefile_written_by(extconf).lines.map(&:chomp)).to eq %w[all: install: clean:]
    end
  end
end
