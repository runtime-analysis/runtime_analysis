# frozen_string_literal: true

require "runtime_analysis/recording/ruby_sink"
require "runtime_analysis/query"
require "delegate"
require "tmpdir"

module RuntimeAnalysis
  module Recording
    RSpec.describe RubySink do
      let(:route) { Struct.new(:id, :parent, :frame, :call_file, :call_line) }

      around do |example|
        Dir.mktmpdir("ra-ruby-sink") do |dir|
          @dir = dir
          example.run
        end
      end

      subject(:sink) { described_class.new(@dir) }

      let(:file) { File.join(@dir, "query_parameters.json") }
      let(:root) { route.new(1, nil, ["Shop", :checkout, "/app/shop.rb", 2, false], "/test/shop_test.rb", 9) }
      let(:inner) { route.new(2, root, ["Shop", :price, "/app/shop.rb", 5, false], "/app/shop.rb", 3) }

      def tree_of(dir)
        trees = Query.load(dir).trees
        expect(trees.size).to eq 1
        trees.first
      end

      def call(step: 1, path: root, **values)
        sink.log_call(stack_uuid: 1, step: step, path: path, call_file: "/test/shop_test.rb", call_line: 9, **values)
      end

      def returned(step: 1, **values)
        sink.log_return(stack_uuid: 1, step: step, return_class: "Array", return_id: 7, **values)
      end

      def recorded
        sink.finish!
        tree_of(@dir)
      end

      def node = recorded.nodes.first

      def written(opcode)
        File.readlines(file).map { |line| JSON.parse(line) }.select { |row| row.first == opcode }
      end

      def numbered(count) = Array.new(count) { |i| "Class#{i}" }

      it "writes a tree the reader reads back, starting the file with the format it is written in" do
        sink.log_entry(stack_uuid: 1, entry_point: "shop_test.rb[1:1]")
        sink.log_call(stack_uuid: 1, step: 1, path: root, call_file: "/test/shop_test.rb", call_line: 9)
        sink.log_call(stack_uuid: 1, step: 2, path: inner, call_file: "/app/shop.rb", call_line: 3,
                      arg_classes: ["String"], receiver_id: 40, arg_ids: [41])
        sink.log_kwargs(stack_uuid: 1, step: 2, kwarg_classes: { loud: "TrueClass" }, kwarg_ids: { loud: 20 })
        sink.log_return(stack_uuid: 1, step: 2, return_class: "Integer", return_id: 7)
        sink.log_unwind(stack_uuid: 1, step: 1, exception_class: "ArgumentError")
        sink.log_answered(stack_uuid: 1, step: 2, name: :anything)
        sink.finish!

        expect(File.readlines(File.join(@dir, "query_parameters.json")).first.strip).to eq "[9,1]"
        tree = tree_of(@dir)
        expect(tree.nodes.map(&:method_identity)).to eq ["Shop#checkout", "Shop#price"]
        price = tree.nodes.last
        expect([price.call.call_file, price.call.call_line, price.parent.method_identity])
          .to eq ["/app/shop.rb", 3, "Shop#checkout"]
        expect([price.return.klass, price.return.oid]).to eq ["Integer", 7]
        expect(price.kwargs.kwargs.map { |kw| [kw.name, kw.klass, kw.oid] }).to eq [["loud", "TrueClass", 20]]
        expect(tree.nodes.first.unwind.klass).to eq "ArgumentError"
      end

      it "writes the callers of a call that was kept alone, so the reader can place it" do
        root
        sink.log_call(stack_uuid: 1, step: 2, path: inner, call_file: "/app/shop.rb", call_line: 3)
        sink.finish!

        price = tree_of(@dir).nodes.last
        expect([price.method_identity, price.parent.method_identity]).to eq ["Shop#price", "Shop#checkout"]
        expect([price.parent.call.call_file, price.parent.call.call_line]).to eq ["/test/shop_test.rb", 9]
      end

      it "says where each method is defined" do
        call

        expect([node.callee.file, node.callee.line]).to eq ["/app/shop.rb", 2]
      end

      it "says which methods are a class's own" do
        opened = route.new(3, nil, ["Shop", :open, "/app/shop.rb", 8, true], "/test/shop_test.rb", 4)
        sink.log_call(stack_uuid: 1, step: 1, path: opened, call_file: "/test/shop_test.rb", call_line: 4)
        sink.finish!

        expect(tree_of(@dir).nodes.map(&:method_identity)).to eq ["Shop.open"]
      end

      context "with a call's arguments" do
        it "writes a call recorded without values as a bare row" do
          call

          expect(node.call.to_h).to include(tier: 1, argc: nil, receiver_oid: nil, args: [])
        end

        it "writes a call that took no arguments as a bare row at tier 2" do
          call(arg_classes: [])

          expect(node.call.to_h).to include(tier: 1, argc: nil, args: [])
        end

        it "names the class of each argument at tier 2" do
          call(arg_classes: %w[String Integer])

          taken = node.call
          expect([taken.tier, taken.argc, taken.args.map(&:to_a)]).to eq [2, 2, [["String", nil], ["Integer", nil]]]
        end

        it "keeps the first sixteen argument classes and says how many there were" do
          call(arg_classes: numbered(17))

          taken = node.call
          expect([taken.argc, taken.args.map(&:klass)]).to eq [17, numbered(16)]
        end

        it "adds the receiver's id and each argument's id at tier 3" do
          call(arg_classes: %w[String Integer], receiver_id: 40, arg_ids: [41, 42])

          taken = node.call
          expect([taken.tier, taken.argc, taken.receiver_oid]).to eq [3, 2, 40]
          expect(taken.args.map(&:to_a)).to eq [["String", 41], ["Integer", 42]]
        end

        it "writes a tier 3 call that took no arguments with its receiver alone" do
          call(receiver_id: 40)

          expect(node.call.to_h).to include(tier: 3, argc: 0, receiver_oid: 40, args: [])
        end

        it "keeps the first sixteen arguments at tier 3 and says how many there were" do
          call(arg_classes: numbered(17), receiver_id: 40, arg_ids: (100..116).to_a)

          taken = node.call
          expect([taken.argc, taken.args.map(&:to_a)]).to eq [17, numbered(16).zip(100..115)]
        end
      end

      context "with what a call returned" do
        it "writes the value's class and id, and no elements for a value that is not a list" do
          call
          returned

          expect(node.return.to_h).to include(klass: "Array", oid: 7, elements: [])
        end

        it "writes an array's elements after its size, each with its class and id" do
          call
          returned(elements: [2, [["String", 5], ["Integer", 6]]])

          expect(node.return.elements.map(&:to_a)).to eq [["String", 5], ["Integer", 6]]
          expect(written(op(:return)).first[5]).to eq 2
        end

        it "keeps the first sixteen elements and the array's true size" do
          call
          returned(elements: [20, numbered(17).zip(100..116)])

          expect(node.return.elements.map(&:to_a)).to eq numbered(16).zip(100..115)
          expect(written(op(:return)).first[5]).to eq 20
        end
      end

      context "with a call's keywords" do
        def keywords = node.kwargs

        it "names each keyword and its class at tier 2" do
          call
          sink.log_kwargs(stack_uuid: 1, step: 1, kwarg_classes: { loud: "TrueClass", times: "Integer" })

          taken = keywords
          expect([taken.tier, taken.kw_argc]).to eq [2, 2]
          expect(taken.kwargs.map(&:to_a)).to eq [["loud", "TrueClass", nil], ["times", "Integer", nil]]
        end

        it "adds each keyword's id at tier 3" do
          call
          sink.log_kwargs(stack_uuid: 1, step: 1, kwarg_classes: { loud: "TrueClass", times: "Integer" },
                          kwarg_ids: { loud: 20, times: 21 })

          taken = keywords
          expect([taken.tier, taken.kw_argc]).to eq [3, 2]
          expect(taken.kwargs.map(&:to_a)).to eq [["loud", "TrueClass", 20], ["times", "Integer", 21]]
        end

        it "keeps the first sixteen keywords and says how many there were" do
          call
          sink.log_kwargs(stack_uuid: 1, step: 1, kwarg_classes: numbered(17).to_h { |name| [name.to_sym, "String"] })

          taken = keywords
          expect([taken.kw_argc, taken.kwargs.map(&:name)]).to eq [17, numbered(16)]
        end
      end

      context "with an exception" do
        it "says where it was raised, and which method was missing on what class" do
          call
          sink.log_unwind(stack_uuid: 1, step: 1, exception_class: "NoMethodError",
                          raised_at: ["/app/shop.rb", 6], missing: [:price, "Shop"])

          expect(node.unwind.to_h)
            .to include(klass: "NoMethodError", file: "/app/shop.rb", line: 6, missing: "price", receiver: "Shop")
        end

        it "leaves the raise site and the missing method empty when the run had neither" do
          call
          sink.log_unwind(stack_uuid: 1, step: 1, exception_class: "ArgumentError")

          expect(node.unwind.to_h)
            .to include(klass: "ArgumentError", file: nil, line: nil, missing: nil, receiver: nil)
        end
      end

      it "stamps a tree with the test, request or job it ran under" do
        sink.log_entry(stack_uuid: 1, entry_point: "shop_test.rb[1:1]")
        call

        expect(recorded.entry_point).to eq "shop_test.rb[1:1]"
      end

      it "writes the request or job a tree ran inside its entry point as a row of its own" do
        sink.log_inner_entry(stack_uuid: 1, identity: "GET /books (BooksController#index)")
        sink.finish!
        names = written(op(:dict)).to_h { |_, id, string| [string, id] }

        expect(written(op(:inner_entry)))
          .to eq [[op(:inner_entry), "#{Process.pid}-1", names.fetch("GET /books (BooksController#index)")]]
      end

      it "names the method a call to method_missing was asked for" do
        call
        sink.log_answered(stack_uuid: 1, step: 1, name: :anything)

        expect(node.answered_for).to eq "anything"
      end

      it "names each tree with the process that wrote it, since forked processes share the file" do
        sink.log_call(stack_uuid: 1, step: 1, path: root, call_file: "/t", call_line: 1)
        sink.log_call(stack_uuid: 2, step: 1, path: root, call_file: "/t", call_line: 1)
        sink.finish!

        expect(Query.load(@dir).trees.map(&:uuid)).to eq ["#{Process.pid}-1", "#{Process.pid}-2"]
      end

      context "with the routes and strings its rows name" do
        it "defines a route once, however many calls take it" do
          3.times { |i| call(step: i + 1) }
          call(step: 4, path: inner)
          sink.finish!

          expect(written(op(:path)).map { |row| row[1] }).to eq [root.id, inner.id]
        end

        it "writes a string once, however many rows name it" do
          3.times { |i| call(step: i + 1, arg_classes: %w[String String]) }
          sink.finish!

          strings = written(op(:dict)).map(&:last)
          expect(strings).to eq ["Shop", "checkout", "/app/shop.rb", "/test/shop_test.rb", "String"]
        end

        it "writes -1 for a line nobody knows and 0 for the caller of a root, as the native sink does" do
          nowhere = route.new(4, nil, ["Shop", :checkout, nil, nil, false], nil, nil)
          sink.log_call(stack_uuid: 1, step: 1, path: nowhere, call_file: nil, call_line: nil)
          sink.finish!

          expect(written(op(:path)).first.values_at(2, 7, 9)).to eq [0, -1, -1]
          expect(written(op(:call)).first[5]).to eq(-1)
          taken = tree_of(@dir).nodes.first
          expect([taken.method_identity, taken.call.call_file, taken.call.call_line]).to eq ["Shop#checkout", nil, nil]
        end
      end

      context "with the file" do
        it "writes nothing until the first row, and closes cleanly having written nothing" do
          sink.finish!

          expect(Dir.children(@dir)).to be_empty
        end

        it "makes the recording directory when it is not there yet" do
          dir = File.join(@dir, "tmp", "recording")
          sink = described_class.new(dir)
          sink.log_call(stack_uuid: 1, step: 1, path: root, call_file: "/t", call_line: 1)
          sink.finish!

          expect(tree_of(dir).nodes.map(&:method_identity)).to eq ["Shop#checkout"]
        end

        it "holds rows back until a hundred are ready, then puts them on disk without being finished" do
          99.times { returned }
          expect(File.size(file)).to eq 0
          returned
          expect(written(op(:return)).size).to eq 100

          99.times { returned }
          expect(written(op(:return)).size).to eq 100
          returned
          expect(written(op(:return)).size).to eq 200
        end

        it "takes rows again after it was finished, adding them to the same file" do
          call
          sink.finish!
          call(step: 2, path: inner)

          expect(recorded.nodes.map(&:method_identity)).to eq ["Shop#checkout", "Shop#price"]
        end
      end

      context "when threads write at once" do
        let(:entered) { Queue.new }
        let(:gate) { Queue.new }

        def stalling(path)
          entered = self.entered
          gate = self.gate
          Class.new(SimpleDelegator) do
            define_method(:frame) do
              entered << true
              gate.pop
              super()
            end
          end.new(path)
        end

        def held_or_done?(thread)
          !thread.alive? || (thread.stop? && thread.backtrace.to_a.first.to_s.include?("synchronize"))
        end

        def once_stalled(thread, &)
          entered.pop
          other = Thread.new(&)
          Thread.pass until held_or_done?(other)
          gate << true
          [thread, other].each(&:join)
        end

        it "keeps every row whole" do
          threads = Array.new(4) do |t|
            Thread.new do
              500.times { |i| sink.log_call(stack_uuid: t + 1, step: i + 1, path: root, call_file: "/t", call_line: i) }
            end
          end
          threads.each(&:join)
          sink.finish!

          expect(written(op(:call)).size).to eq 2000
        end

        it "never names a route in a call before another thread has finished defining it" do
          slow = stalling(root)
          sink
          once_stalled(Thread.new { call(path: slow) }) { call(step: 2) }

          expect(recorded.nodes.map(&:method_identity)).to eq ["Shop#checkout", "Shop#checkout"]
        end

        it "waits for a row in progress before closing, so the file is opened once" do
          call
          slow = stalling(inner)
          once_stalled(Thread.new { call(step: 2, path: slow) }) { sink.finish! }

          expect(recorded.nodes.map(&:method_identity)).to eq ["Shop#checkout", "Shop#price"]
          expect(written(op(:format)).size).to eq 1
        end
      end
    end
  end
end
