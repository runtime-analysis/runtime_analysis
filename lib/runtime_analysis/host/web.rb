# frozen_string_literal: true

require "json"

module RuntimeAnalysis
  module Host
    module Web
      STATS = ["", "/", "/stats"].freeze
      READS = %w[GET HEAD].freeze
      JSON_HEADERS = { "content-type" => "application/json", "cache-control" => "no-store" }.freeze

      module_function

      def call(env)
        return [404, { "content-type" => "text/plain" }, ["Not found\n"]] unless STATS.include?(env.fetch("PATH_INFO"))
        return [405, { "allow" => READS.join(", ") }, []] unless READS.include?(env.fetch("REQUEST_METHOD"))

        [200, JSON_HEADERS.dup, env.fetch("REQUEST_METHOD") == "HEAD" ? [] : [JSON.generate(RuntimeAnalysis.stats)]]
      end
    end
  end
end
