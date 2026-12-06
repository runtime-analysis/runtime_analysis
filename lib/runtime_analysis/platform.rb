# frozen_string_literal: true

module RuntimeAnalysis
  module Platform
    module_function

    def monotonic_seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    def discard = File::NULL

    def search_path_separator = File::PATH_SEPARATOR

    def without_waiting = Process::WNOHANG

    def exit_status = Process::Status

    def unbounded = Float::INFINITY

    def reading_without_waiting = File::RDONLY | File::NONBLOCK

    def c_compiler
      require "rbconfig"
      RbConfig::CONFIG.fetch("CC")
    end

    def lib = File.expand_path("..", __dir__)

    def gem_root = File.dirname(lib)
  end
end
