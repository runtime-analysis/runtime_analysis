# frozen_string_literal: true

require_relative "named_constants"
require "fileutils"
require_relative "scratch_directory"
require_relative "recorded_values_domain"

module RecordedValues
  module_function

  def dir
    @dir ||= record!
  end

  def root
    File.dirname(dir)
  end

  def source
    File.read(File.join(root, "app/vx.rb"))
  end

  def record!
    dir = ScratchDirectory.make("ra-values")
    domain = File.join(dir, "app", "vx.rb")
    FileUtils.mkdir_p(File.dirname(domain))
    File.write(domain, DOMAIN)
    configure(dir)
    RuntimeAnalysis.start!
    load domain
    scenario
    RuntimeAnalysis.finish!
    File.join(dir, "recording")
  end

  def configure(dir)
    RuntimeAnalysis.instance_variable_set(:@configuration, nil)
    RuntimeAnalysis.configure do |c|
      c.included = [File.join(dir, "app")]
      c.recording_dir = File.join(dir, "recording")
      c.tier = 4
    end
  end

  def scenario
    planner = vx[:Planner].new(vx[:Catalog].new([vx[:Lesson].new("Kana", 20), vx[:Lesson].new("Kanji", 45)]))
    RuntimeAnalysis.with_entry_point("./spec/planner_spec.rb:5") do
      planner.plan("Kana")
      planner.plan("Missing")
    end
    RuntimeAnalysis.with_entry_point("./spec/planner_spec.rb:12") do
      planner.total_minutes
      planner.shouted
    end
    RuntimeAnalysis.with_entry_point("./spec/registry_spec.rb:3") do
      vx[:Registry].default.award(vx[:Badge], "gold")
      vx[:Registry].new.kinds
    end
    RuntimeAnalysis.with_entry_point("./spec/listener_spec.rb:4") do
      vx[:Listener].new.created(vx[:Event].new(type: "KANJI"))
    end
  end

  def vx = Vx.extend(NamedConstants)
end
