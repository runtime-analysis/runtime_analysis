# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module ActiveSupport
          STRING = %w[camelize camelcase underscore titleize titlecase humanize pluralize singularize dasherize
                      parameterize classify demodulize deconstantize tableize foreign_key squish truncate
                      strip_heredoc upcase_first downcase_first indent].freeze
          DURATION = %w[second seconds minute minutes hour hours day days week weeks fortnight fortnights
                        month months year years].freeze
          HASH = %w[symbolize_keys stringify_keys deep_symbolize_keys deep_stringify_keys deep_merge
                    reverse_merge deep_dup compact_blank].freeze

          RETURNS = {
            "String" => STRING.to_h { |name| [name, ["String"]] },
            "Numeric" => DURATION.to_h { |name| [name, ["ActiveSupport::Duration"]] },
            "Hash" => HASH.to_h { |name| [name, ["Hash"]] }
                          .merge("with_indifferent_access" => ["ActiveSupport::HashWithIndifferentAccess"]),
            "Object" => { "blank?" => ["bool"], "present?" => ["bool"], "in?" => ["bool"],
                          "presence" => %w[self nil], "to_json" => ["String"], "to_param" => ["String"],
                          "to_query" => ["String"] }
          }.freeze

          def self.returns = RETURNS
        end
      end
    end
  end
end
