# frozen_string_literal: true

require "runtime_analysis"
require "runtime_analysis/query"
require "tmpdir"
require "fileutils"
require "securerandom"
require "logger"
require "stringio"
require_relative "named_constants"

module RuntimeAnalysis
  module Host
    module ErrorsOnlyApp
      SOURCE = <<~RUBY
        class %<name>s
          Gone = Class.new(StandardError)

          def self.call(env)
            case env["PATH_INFO"]
            when "/title" then [200, {}, [new.title]]
            when "/gone" then raise Gone, "no such record"
            when "/handled" then [200, {}, [new.handled(env["report"])]]
            else [200, {}, [new.greeting]]
            end
          end

          def title = nickname.upcase
          def nickname = @nickname
          def greeting = "hello"

          def handled(report)
            title
          rescue NoMethodError => e
            report.call(e)
            "sorry"
          end
        end
      RUBY

      def self.included(base)
        base.around do |example|
          Dir.mktmpdir do |dir|
            @dir = File.realpath(dir)
            example.run
          ensure
            stop_recording
          end
        end
      end

      def recording = File.join(@dir, "rec")
      def app_file = File.join(@dir, "app", "ra_shop.rb")
      def app_name = @app_name ||= "RaShop#{SecureRandom.hex(4)}"

      def app
        @app ||= begin
          FileUtils.mkdir_p(File.dirname(app_file))
          File.write(app_file, format(SOURCE, name: app_name))
          load app_file
          Object.const_get(app_name).extend(NamedConstants)
        end
      end

      def start_recording(signal: nil, **settings)
        %i[@configuration @logger].each { |name| RuntimeAnalysis.instance_variable_set(name, nil) }
        RuntimeAnalysis.instance_variable_set(:@running, false)
        RuntimeAnalysis.configure do |c|
          c.included = [File.join(@dir, "app")]
          c.recording_dir = recording
          c.errors_only = true
          c.error_signal = signal
          settings.each { |name, value| c.public_send("#{name}=", value) }
        end
        RuntimeAnalysis.start!
      end

      def stop_recording
        RuntimeAnalysis.finish!
        RuntimeAnalysis.instance_variable_set(:@configuration, nil)
      end

      def stack(*middlewares)
        [Middleware, *middlewares].reverse.reduce(app) { |inner, middleware| middleware.new(inner) }
      end

      def env(path, **extra) = { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "rack.input" => StringIO.new, **extra }

      def get(served, path, **extra)
        served.call(env(path, **extra))
      rescue StandardError => e
        e
      end

      def segments
        RuntimeAnalysis.finish!
        Dir.exist?(recording) ? Query.segments(recording) : []
      end

      def kept_requests
        segments
        Query.load(recording).trees.map(&:entry_point).uniq
      end
    end
  end
end
