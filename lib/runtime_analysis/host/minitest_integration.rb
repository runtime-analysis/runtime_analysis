# frozen_string_literal: true

require "pathname"

module RuntimeAnalysis
  module Host
    module MinitestIntegration
      def self.follow = Minitest::Test.prepend(self)

      def run
        RuntimeAnalysis.with_entry_point(runtime_analysis_entry_point) { super }
      end

      private

      def runtime_analysis_entry_point
        file, line = method(name).source_location
        "./#{Pathname(File.expand_path(file)).relative_path_from(Pathname.pwd)}:#{line}"
      end
    end
  end
end
