# frozen_string_literal: true

require "runtime_analysis/query/index/static"
require_relative "synthetic_graph"

module RuntimeAnalysis
  module Query
    module Index
      module ReceiverNamedGraph
        module_function

        def recorded(root: SyntheticGraph.default_root)
          SyntheticGraph.build(
            root: root,
            files: { "Rooms::Open" => "app/models/room.rb", "Rooms::Closed" => "app/models/room.rb" },
            calls: [{ from: "Message#deliver", to: "Rooms::Open#receive", count: 2, spec: true },
                    { from: "Webhook#reply", to: "Rooms::Closed#receive", count: 3 }]
          )
        end

        def declared
          Static.method_entry(
            identity: "Room#receive", klass: "Room", name: "receive", class_method: false, visibility: :public,
            file: "app/models/room.rb", line: 3, end_line: 5, params: []
          )
        end
      end

      def self.receiver_named = ReceiverNamedGraph
    end
  end
end
