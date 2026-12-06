# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require_relative "scratch_directory"

module WrittenProject
  module_function

  def root(files)
    dir = ScratchDirectory.make("ra-written")
    files.each { |path, source| write(File.join(dir, path), source) }
    dir
  end

  def write(path, source)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, source)
  end
end
