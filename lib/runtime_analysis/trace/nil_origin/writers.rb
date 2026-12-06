# frozen_string_literal: true

# no-unit-test: its order and wording are asserted in trace/nil_origin/stored_spec.rb.

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Writers
        MOST = 5
        TOUCHING = %w[update form assignment].freeze
        UNCHECKED = %w[update_all update_columns raw_sql].freeze
        ORDER = %i[added_after ran never_ran untouched].freeze
        WHY = {
          "migration" => "added the column with no default and no backfill",
          "callback" => "a callback of the model assigns it",
          "normalizes" => "normalises the value, which can give nil",
          "create_without" => "creates the row without it",
          "import" => "an import creates the row",
          "seed" => "the seeds create the row",
          "form" => "a form field that can be sent blank",
          "insert_all" => "inserts rows with no callback"
        }.freeze

        def initialize(sites, row)
          @sites = sites
          @row = row
        end

        def told
          ranked = ORDER.flat_map { |standing| @sites.select { |site| standing(site) == standing } }
          ranked.first(MOST).map { |site| said(site) }
        end

        private

        def said(site)
          { file: site.fetch("file"), line: site.fetch("line"), how: site.fetch("how"), why: why(site) }
        end

        def standing(site)
          return :added_after if added_after?(site)
          return :untouched if untouched?(site)

          never_ran?(site) ? :never_ran : :ran
        end

        def added_after?(site) = site.fetch("how") == "migration" && @row.include?("created_before_column_added")
        def untouched?(site) = TOUCHING.include?(site.fetch("how")) && @row.include?("never_updated")
        def never_ran?(site) = site["ran"]&.zero?

        def why(site)
          [reason(site), ("never ran in a recording" if never_ran?(site)),
           ("the row was never updated" if untouched?(site))].compact.join("; ")
        end

        def reason(site)
          how = site.fetch("how")
          return "#{WHY.fetch(how)}, after this row was created" if added_after?(site)
          return unchecked(site) if UNCHECKED.include?(how)
          return "may set it through #{splat(site)}" if how == "create_open"

          WHY.key?(how) ? left_out(site, WHY.fetch(how)) : assigned(site)
        end

        def splat(site) = site.key?("through") ? "`#{site.fetch("through")}`" : "a splat"

        def unchecked(site)
          "#{site["nil"] ? "writes nil" : "writes it"}, with no validation or callback"
        end

        def left_out(site, reason)
          site.fetch("how") == "insert_all" && site["nil"] ? "#{reason} and without this column" : reason
        end

        def assigned(site) = site["nil"] ? "assigns nil" : "assigns a value that can be nil"
      end
    end
  end
end
