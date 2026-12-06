# frozen_string_literal: true

# no-unit-test: asserted through the root's calls by runtime_analysis_spec.rb, reports_spec.rb,
# rspec_integration_spec.rb, middleware_spec.rb and web_spec.rb

require_relative "host/middleware"
require_relative "host/reports"
require_relative "host/job_runners"
require_relative "host/web"
require_relative "host/declared"
require_relative "host/railtie"

module RuntimeAnalysis
  module Host
    module_function

    def middleware = Middleware

    def web = Web

    def reported(error, &) = Reports.reported(error, &)

    def remembering(&) = Reports.remembering(&)

    def install_job_runners = JobRunners.install

    def follow(framework)
      case framework
      when :rspec then RSpecIntegration.follow
      when :minitest then MinitestIntegration.follow
      end
    end
  end
end
