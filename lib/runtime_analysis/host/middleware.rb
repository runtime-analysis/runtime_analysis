# frozen_string_literal: true

module RuntimeAnalysis
  module Host
    class Middleware
      def initialize(app, entry_point: true)
        @app = app
        @entry_point = entry_point
      end

      def call(env)
        identity = Failsafe.attempt { identity(env) }
        RuntimeAnalysis.request(identity) { @app.call(env) }
      end

      private

      def identity(env)
        "#{env.fetch("REQUEST_METHOD")} #{env.fetch("PATH_INFO")}" if @entry_point
      end
    end
  end
end
