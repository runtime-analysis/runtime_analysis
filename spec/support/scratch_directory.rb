# frozen_string_literal: true

require "tmpdir"
require "fileutils"

module ScratchDirectory
  module_function

  def make(prefix)
    directory = Dir.mktmpdir(prefix)
    owner = Process.pid
    at_exit { FileUtils.rm_rf(directory) if Process.pid == owner }
    directory
  end
end
