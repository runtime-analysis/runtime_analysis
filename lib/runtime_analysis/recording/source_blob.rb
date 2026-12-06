# frozen_string_literal: true

# no-unit-test: asserted through recording_spec.rb and run_manifest_spec.rb, which pin sources by blob id.

require_relative "blob"

module RuntimeAnalysis
  module Recording
    module SourceBlob
      module_function

      def of(path, like:)
        content = File.binread(path)
        Blob.id(content, like: like)
      rescue SystemCallError
        nil
      end
    end
  end
end
