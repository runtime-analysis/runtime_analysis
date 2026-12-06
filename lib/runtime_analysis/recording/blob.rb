# frozen_string_literal: true

require "digest"

module RuntimeAnalysis
  module Recording
    module Blob
      module_function

      SHA256_ID_LENGTH = 64

      def id(content, like: nil) = algorithm_of(like).hexdigest("blob #{content.bytesize}\0#{content}")

      def algorithm_of(repository_id) = repository_id.to_s.length == SHA256_ID_LENGTH ? Digest::SHA256 : Digest::SHA1
    end
  end
end
