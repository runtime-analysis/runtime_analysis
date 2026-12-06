# frozen_string_literal: true

# no-unit-test: one-line installer; the hook it installs is covered by minitest_integration_spec.rb

require "minitest"
require "runtime_analysis"
require_relative "host/minitest_integration"

RuntimeAnalysis.follow(:minitest)
