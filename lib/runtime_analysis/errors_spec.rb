# frozen_string_literal: true

require "open3"
require "rbconfig"
require "timeout"
require "optparse"
require "json"

module RuntimeAnalysis
  RSpec.describe Errors do
    it "names each failure of the system by what it means to the gem" do
      expect(%i[missing_file reader_gone disk_full out_of_memory no_child_left not_permitted]
        .to_h { |name| [name, described_class.public_send(name)] })
        .to eq(missing_file: Errno::ENOENT, reader_gone: Errno::EPIPE, disk_full: Errno::ENOSPC,
               out_of_memory: Errno::ENOMEM, no_child_left: Errno::ECHILD, not_permitted: Errno::EACCES)
    end

    it "names text that is not JSON" do
      expect(described_class.unreadable_json).to be JSON::ParserError
    end

    it "names a wait that ran out of time" do
      expect(described_class.timed_out).to be Timeout::Error
    end

    it "names command-line options that cannot be used" do
      expect(described_class.unusable_options).to be OptionParser::ParseError
    end

    it "can be rescued by name" do
      caught = begin
        File.read("/ra-no-such-file")
      rescue described_class.missing_file => e
        e
      end

      expect(caught).to be_a(SystemCallError)
    end

    it "loads neither timeout nor optparse nor json until one of them is asked for" do
      script = 'require "runtime_analysis/errors"; require "runtime_analysis/platform"; ' \
               'puts $LOADED_FEATURES.grep(%r{/(timeout|optparse|json)\.rb\z}).size'
      quiet_ruby = [{ "RUBYOPT" => "" }, RbConfig.ruby, "--disable-gems", "-I", Platform.lib]
      loaded, = Open3.capture2(*quiet_ruby, "-e", script)

      expect(loaded.strip).to eq "0"
    end
  end
end
