# frozen_string_literal: true

module RuntimeAnalysis
  module Host
    module RSpecIntegration
      module_function

      def follow = RSpec.configure { |config| install(config) }

      def install(config)
        config.around do |example|
          RuntimeAnalysis.with_entry_point(example.location) { example.run }
        end
      end
    end
  end
end
