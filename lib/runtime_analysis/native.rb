# frozen_string_literal: true

require_relative "native/build"
require_relative "native/byte_size"

module RuntimeAnalysis
  module Native
    INSTALLED_GEM_FEATURE = "runtime_analysis/native_ext"
    FEATURES = [Build.feature, INSTALLED_GEM_FEATURE].freeze

    class Missing < LoadError; end

    @problems = []
    LOADED = FEATURES.any? do |feature|
      require feature
      true
    rescue LoadError => e
      @problems << e.message
      false
    end
    require_relative "native/sink" if LOADED

    def self.problems
      @problems
    end

    def self.loaded?
      LOADED
    end

    def self.require!
      raise Missing, missing unless loaded?
    end

    def self.wrapper = (Wrapper if loaded?)

    def self.sink = (Sink if loaded?)

    def self.testing = (Testing if const_defined?(:Testing, false))

    def self.rows = (loaded? ? Sink.rows : {})

    def self.logger(recording_dir:, rotate: {}, retain: nil, **shape)
      require!
      rotation = RotationPolicy.new(**rotate, retain: retain)
      CallSiteLogger.new(nil, recording_dir: recording_dir, rotation: rotation, **shape)
    end

    def self.bytes(size) = ByteSize.parse(size)

    def self.root = File.expand_path("../..", __dir__)

    def self.installed?
      Gem.path.any? { |home| root.start_with?(File.join(home, "gems", "")) }
    end

    def self.missing
      <<~MESSAGE
        runtime_analysis records through its native extension, which is not built for Ruby #{RUBY_VERSION} on #{RUBY_PLATFORM}.
          #{fix}
          Ruby said: #{problems.join(" / ")}
      MESSAGE
    end

    def self.fix
      return "It is built on CRuby alone. Record without it: config.mechanism = :pure" unless RUBY_ENGINE == "ruby"
      return "Build it with: gem pristine runtime_analysis" if installed?

      "Build it by running: cd #{root} && bundle exec rake compile"
    end
  end
end

require "runtime_analysis/native/call_site_logger"
