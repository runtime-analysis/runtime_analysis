# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      module SyntheticTrees
        module_function

        def add(builder, files, tree, index)
          Integer(tree.fetch(:count, 1)).times do |copy|
            uuid = "3-#{index}-#{copy}-#{tree[:started]}"
            builder << Reading.row(:entry, uuid: uuid, identity: SyntheticGraph.entry(tree))
            runs[uuid] = run_of(tree) if tree[:started]
            calls = Calls.new(builder, files, uuid, 0)
            tree[:calls].each { |call| calls.nest(SyntheticGraph.chain_root(files, tree), call) }
          end
        end

        def runs
          @runs ||= {}
        end

        def run_of(tree)
          Recording.run(started_at: tree[:started], tier: tree.fetch(:tier, 4),
                        sources: tree[:sources].to_h, environment: tree[:environment])
        end

        def stamp(trees)
          trees.each { |tree| tree.run = runs[tree.uuid] if runs.key?(tree.uuid) }
        end

        Calls = Struct.new(:builder, :files, :uuid, :steps) do
          def nest(container, call)
            step = (self.steps += 1)
            callee = SyntheticGraph.frame(files, call[:call])
            builder << SyntheticTrees.nested_row(uuid, step, container, callee, call)
            Array(call[:calls]).each { |child| nest(callee, child) }
            outcome = SyntheticTrees.outcome_row(uuid, step, call)
            builder << outcome if outcome
          end
        end

        def nested_row(uuid, step, container, callee, call)
          args = Array(call[:args]).each_with_index.map { |klass, pos| Reading.row(:arg, klass, 1000 + pos) }
          Reading.row(:call, uuid: uuid, step: step, call_file: container.file,
                             call_line: call.fetch(:at, container.main? ? container.line : 1),
                             container: container, callee: callee, tier: 3, argc: args.size,
                             receiver_oid: 500, args: args)
        end

        def outcome_row(uuid, step, call)
          if call[:raises]
            raised = call[:raises]
            file = "#{SyntheticGraph.default_root}/#{raised[:file]}"
            Reading.row(:unwind, uuid: uuid, step: step, klass: raised[:klass], line: raised[:line],
                                 file: file, missing: raised[:missing], receiver: raised[:receiver])
          elsif call[:returns]
            Reading.row(:return, uuid: uuid, step: step, klass: call[:returns], oid: 700, elements: [])
          end
        end
      end
    end
  end
end
