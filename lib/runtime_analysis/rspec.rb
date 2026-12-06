# frozen_string_literal: true

# no-unit-test: one-line installer; the hook it installs is covered by rspec_integration_spec.rb

require "runtime_analysis"
require_relative "host/rspec_integration"

RuntimeAnalysis.follow(:rspec)
