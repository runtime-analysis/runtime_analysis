# frozen_string_literal: true

require "runtime_analysis/query/index"
require_relative "synthetic_trees"

module RuntimeAnalysis
  module Query
    module Index
      module SyntheticGraph
        ROOT = "/proj"

        module_function

        def build(files:, calls: [], chains: [], trees: [], root: ROOT)
          @root = root
          builder = []
          calls.each_with_index { |call, index| add_trees(builder, files, call, index) }
          chains.each_with_index { |chain, index| add_chains(builder, files, chain, index) }
          trees.each_with_index { |tree, index| SyntheticTrees.add(builder, files, tree, index) }
          Graph.new(Struct.new(:trees).new(SyntheticTrees.stamp(Reading.trees(builder))))
        ensure
          @root = nil
        end

        def root
          @root || ROOT
        end

        def kwargs(sent:, **fields)
          rows = sent.map { |name, (klass, oid)| Reading.row(:kwarg, name, klass, oid) }
          Reading.row(:kwargs, **fields, kwargs: rows)
        end

        def default_root = ROOT

        def project
          Project.new(ROOT)
        end

        def add_trees(builder, files, call, index)
          Integer(call.fetch(:count, 1)).times do |copy|
            uuid = "1-#{index}-#{copy}"
            builder << Reading.row(:entry, uuid: uuid, identity: entry(call))
            builder << row(uuid, [main_frame(files, call[:from]), frame(files, call[:from])], call, copy)
            builder << row(uuid, [frame(files, call[:from]), frame(files, call[:to])], call, copy)
            add_kwargs(builder, uuid, call)
            add_return(builder, uuid, call, copy)
          end
        end

        def add_chains(builder, files, chain, index)
          frames = [chain_root(files, chain), *chain[:path].map { |identity| frame(files, identity) }]
          Integer(chain.fetch(:count, 1)).times do |copy|
            uuid = "2-#{index}-#{copy}"
            builder << Reading.row(:entry, uuid: uuid, identity: entry(chain))
            frames.each_cons(2).with_index(1) do |(container, callee), step|
              builder << chain_row(uuid, step, container, callee)
            end
          end
        end

        def chain_root(_files, chain)
          site = chain[:site] ? "#{root}/#{chain[:site]}" : "/gems/framework/lib/dispatch.rb"
          Reading.row(:frame, MAIN, false, MAIN, site, chain.fetch(:line, 1))
        end

        def chain_row(uuid, step, container, callee)
          Reading.row(:call, uuid: uuid, step: step, call_file: container.file,
                             call_line: container.main? ? container.line : 1,
                             container: container, callee: callee, tier: 1, argc: nil,
                             receiver_oid: nil, args: [])
        end

        def entry(call)
          return "#{call[:site]}:#{call.fetch(:line, 1)}" if call[:spec] && call[:site]

          call[:spec] ? "spec/synthetic_spec.rb:1" : "GET /synthetic (SyntheticController#show)"
        end

        def row(uuid, frames, call, copy)
          container, callee = frames
          args = Array(call[:args]).each_with_index.map { |klass, pos| Reading.row(:arg, klass, 1000 + pos) }
          Reading.row(
            :call, uuid: uuid, step: container.main? ? 1 : 2, call_file: site(container, call),
                   call_line: call.fetch(:line, 1), container: container, callee: callee, tier: 3, argc: args.size,
                   receiver_oid: 500 + copy, args: args
          )
        end

        def site(container, call)
          call[:site] ? "#{root}/#{call[:site]}" : container.file
        end

        def add_kwargs(builder, uuid, call)
          sent = call[:kwargs]
          builder << kwargs(uuid: uuid, step: 2, tier: 3, kw_argc: sent.size, sent: sent) if sent
        end

        def add_return(builder, uuid, call, copy)
          return unless call[:returns]

          builder << Reading.row(:return, uuid: uuid, step: 2, klass: call[:returns], oid: 700 + copy, elements: [])
        end

        def frame(files, identity)
          klass, name = identity.split(/[#.]/, 2)
          Reading.row(:frame, klass, identity.include?("."), name, path(files, klass), 3)
        end

        def main_frame(files, identity)
          klass, = identity.split(/[#.]/, 2)
          Reading.row(:frame, MAIN, false, MAIN, path(files, klass), 1)
        end

        def path(files, klass)
          "#{root}/#{files.fetch(klass) { "app/models/#{klass.gsub("::", "/").downcase}.rb" }}"
        end
      end

      def self.synthetic = SyntheticGraph
    end
  end
end
