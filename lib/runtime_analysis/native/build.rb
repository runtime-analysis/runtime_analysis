# frozen_string_literal: true

module RuntimeAnalysis
  module Native
    module Build
      module_function

      def tag(version: RUBY_VERSION, platform: RUBY_PLATFORM)
        "#{version}-#{platform}"
      end

      def feature(**build)
        "runtime_analysis/native_ext/#{tag(**build)}/native_ext"
      end
    end
  end
end
