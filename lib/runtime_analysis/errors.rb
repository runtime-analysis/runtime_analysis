# frozen_string_literal: true

module RuntimeAnalysis
  module Errors
    module_function

    def missing_file = Errno::ENOENT

    def reader_gone = Errno::EPIPE

    def disk_full = Errno::ENOSPC

    def out_of_memory = Errno::ENOMEM

    def no_child_left = Errno::ECHILD

    def not_permitted = Errno::EACCES

    def unreadable_json
      require "json"
      JSON::ParserError
    end

    def timed_out
      require "timeout"
      Timeout::Error
    end

    def unusable_options
      require "optparse"
      OptionParser::ParseError
    end
  end
end
