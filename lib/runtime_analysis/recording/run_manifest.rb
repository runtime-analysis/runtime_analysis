# frozen_string_literal: true

require "json"
require "fileutils"
require "socket"
require "time"
require_relative "source_blob"
require "runtime_analysis/version"
require_relative "format"
require "runtime_analysis/errors"
require "runtime_analysis/platform"

module RuntimeAnalysis
  module Recording
    module RunManifest
      Run = Struct.new(:pid, :environment, :label, :probe, :started_at, :ended_at, :hostname, :git_sha, :tier,
                       :adaptive, :recorder, :trees, :entry_points, :run_entry_points, :entry_points_capped, :sources,
                       keyword_init: true)

      GEM = File.expand_path("../../..", __dir__)
      GEMSPEC = ":./runtime_analysis.gemspec"
      ENVIRONMENTS = %w[RAILS_ENV RACK_ENV APP_ENV].freeze

      LISTED = 50

      module_function

      def write(config, pid: Process.pid, now: Time.now)
        FileUtils.mkdir_p(config.recording_dir)
        File.write(path(config.recording_dir, pid), JSON.generate(fields(config, pid, now)))
      end

      def fields(config, pid, now)
        { pid: pid, environment: environment(config), label: config.label, probe: config.probe,
          started_at: now.utc.iso8601, hostname: Socket.gethostname, git_sha: git_sha, tier: config.tier,
          adaptive: config.adaptive ? true : false, recorder: recorder }
      end

      def environment(config)
        config.environment || ENV.values_at(*ENVIRONMENTS).compact.first || ("test" if test_frameworks.any?)
      end

      def test_frameworks
        [defined?(::RSpec.configure), Object.const_defined?("Minitest::Test")]
      end

      def recorder(gem = GEM)
        { version: VERSION, sha: git("-C", gem, "rev-parse", "HEAD", GEMSPEC)&.lines&.first&.chomp,
          format: Format.meaning }
      end

      def pin(config, files, pid: Process.pid)
        change(config, pid) { |said| { "sources" => blobs(files, said["git_sha"]) } }
      end

      def seen(config, tally, pid: Process.pid, now: Time.now)
        add(config, pid, tally.to_h.merge("environment" => environment(config), "ended_at" => now.utc.iso8601))
      end

      def never_wrapped(config, methods, pid: Process.pid)
        add(config, pid, "never_wrapped" => { "count" => methods.size, "methods" => methods.first(LISTED) })
      end

      def add(config, pid, fields) = change(config, pid) { fields }

      def change(config, pid)
        file = path(config.recording_dir, pid)
        said = said(config, file, pid)
        replace(file, JSON.generate(said.merge(yield(said))))
      rescue SystemCallError, Errors.unreadable_json
        nil
      end

      def said(config, file, pid)
        JSON.parse(File.read(file))
      rescue Errors.missing_file
        fields(config, pid, Time.now).transform_keys(&:to_s)
      end

      def replace(file, content)
        File.write("#{file}.new", content)
        File.rename("#{file}.new", file)
      end

      def blobs(files, commit)
        files.filter_map { |source| (blob = SourceBlob.of(source, like: commit)) && [source, blob] }
      end

      def run(**fields) = Run.new(**fields)

      def read_all(dir)
        Dir.glob(File.join(dir, "run.*.json")).to_h do |file|
          fields = JSON.parse(File.read(file), symbolize_names: true)
          run = Run.new(**fields.slice(*Run.members), sources: fields[:sources].to_h)
          [run.pid, run]
        end
      end

      def path(dir, pid)
        File.join(dir, format("run.%d.json", pid))
      end

      def git_sha = git("rev-parse", "HEAD")&.chomp

      def git(*command)
        said = IO.popen(["git", *command], err: Platform.discard, &:read)
        said if Process.last_status.success?
      rescue SystemCallError
        nil
      end
    end
  end
end
