# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"
$LOAD_PATH.unshift(File.expand_path("lib", __dir__))
load File.expand_path("tasks/compile.rake", __dir__)

RSpec::Core::RakeTask.new(:spec) do |t|
  t.pattern = "{lib,spec}/**/*_spec.rb"
end

task default: %i[compile spec]
