# frozen_string_literal: true

require "digest"

module RuntimeAnalysis
  module Recording
    module Blob
      module_function

      def id(content) = Digest::SHA1.hexdigest("blob #{content.bytesize}\0#{content}")
    end
  end
end
