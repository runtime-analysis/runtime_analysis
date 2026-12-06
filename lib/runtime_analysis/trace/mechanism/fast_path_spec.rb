# frozen_string_literal: true

require "runtime_analysis"
require "runtime_analysis/query"
require "tmpdir"
require "fileutils"

module RuntimeAnalysis
  module Trace
    module Mechanism
      RSpec.describe "the wrapper's fast path", :extension,
                     mutant_expression: %w[RuntimeAnalysis::Trace::Mechanism::Wrapper*
                                           RuntimeAnalysis::Trace::Mechanism::NativeAsks*
                                           RuntimeAnalysis::Trace::Mechanism::NativeSync*
                                           RuntimeAnalysis::Trace::Installer::Wrapping*] do
        around do |example|
          Dir.mktmpdir("ra-fast") do |dir|
            @dir = File.realpath(dir)
            example.run
          end
        end

        let(:app) { File.join(@dir, "app") }
        let(:rotate) { nil }
        let(:tier) { 1 }
        let(:adaptive) { false }
        let(:mechanism) { :native }
        let(:record_ivars) { false }

        before { Native.testing.patient = true }

        before do
          FileUtils.mkdir_p(app)
          File.write(File.join(app, "shop.rb"), <<~RUBY)
            class FastShop
              def checkout(items) = items.sum { |item| price(item) } + tax
              def price(item) = lookup(item) * 2
              def lookup(item) = item.size
              def tax = 3
              def late = tax
              def failing = raise(ArgumentError, "no")
              def refuse(error) = raise(error)
              def relay(error) = refuse(error)
              def guarded = (failing rescue lookup("recovered"))
              def each_item(items) = items.each { |item| yield item }
              def first_size(items) = each_item(items) { |item| return lookup(item) }
              def in_fiber(items) = Fiber.new { checkout(items) }.resume
              def busy(item) = [#{Array.new(100) { |i| "via#{i}(item)" }.join(", ")}]
              def priced(item, quantity = 1, *) = lookup(item) * quantity
              def options(item, loud: false, **rest) = loud ? item.upcase : rest.size
              def settings(_item, given = {}) = given.size
              def several(item) = [item, item.size, nil, :sym, 1.5, FastShop, Object.new]
              def kind(klass, mod) = [klass, mod]
              def many(*items) = items
              def proxy = BasicObject.new
              def unnamed = Class.new(StandardError).new("x")
              def lost = nope_not_here
              def echo(value) = value
              def again = self
              def passing(item, **given) = options(item, **given)
              def largest = #{(2**62) - 1}
              def largest_of_all = [largest]
              def large(most, least) = [echo(most), echo(least), largest_of_all, options("tea", loud: most), echo(1)]

              def errand(item)
                [priced(item, 2, :extra), options(item, loud: true, tags: [item], "odd" => 1), settings(item, size: 1),
                 several(item), kind(FastShop, Comparable), many(*1..20), settings(proxy), priced(item),
                 many(unnamed), guarded, (lost rescue nil), options(item, loud: false, tags: [item]),
                 kind(self, FastShop)]
              end
              #{Array.new(100) { |i| "def via#{i}(item) = lookup(item)" }.join("\n")}
              def stashing(items) = items.map { |item| stash(item) }
              def remembering(items) = items.map { |item| remember(item) }
              def remember(item) = @remembered ||= item
              Pair = Struct.new(:left)
              def lefts(items) = items.map { |item| Pair.new(item).left }

              def stash(item)
                @kept = item
                @gone = nil
                item
              end

              def in_threads(items) = Array.new(3) { Thread.new { checkout(items) } }.each(&:join)

              def in_child(items)
                Process.wait(fork do
                  checkout(items)
                  RuntimeAnalysis.finish!
                  exit!(0)
                end)
                tax
              end
            end
          RUBY
        end

        after do
          RuntimeAnalysis.finish! if RuntimeAnalysis.running?
          Native.testing.fast_path = false
          Native.testing.patient = false
          Object.send(:remove_const, :FastShop) if Object.const_defined?(:FastShop)
          RuntimeAnalysis.instance_variable_set(:@configuration, nil)
        end

        def recording_of(fast, through = nil) = File.join(@dir, "#{through || mechanism}-#{fast ? "fast" : "slow"}")

        def record(fast:, through: nil, &scenario)
          recording = recording_of(fast, through)
          RuntimeAnalysis.instance_variable_set(:@configuration, nil)
          RuntimeAnalysis.configure do |c|
            c.included = [app]
            c.recording_dir = recording
            c.tier = tier
            c.adaptive = adaptive
            c.rotate = rotate
            c.mechanism = through || mechanism
            c.record_ivars = record_ivars
          end
          RuntimeAnalysis.start!
          Native.testing.fast_path = fast
          before = Native.stats[:fast]
          load File.join(app, "shop.rb")
          scenario.call(FastShop.new)
          took_fast = Native.stats[:fast] - before
          (@gate ||= {})[fast] = RuntimeAnalysis.stats.slice(:recorded, :skipped)
          RuntimeAnalysis.finish!
          Object.send(:remove_const, :FastShop)
          [trees(recording), took_fast]
        end

        def trees(recording)
          Query.load(recording).trees.map do |tree|
            places = Hash.new { |seen, oid| seen[oid] = seen.size }
            tree.nodes.map { |node| [*edge(node), *carried(node, places)] }
          end.sort_by(&:inspect)
        end

        def edge(node)
          [node.step, node.method_identity, node.parent&.method_identity, File.basename(node.call.call_file.to_s),
           node.call.call_line]
        end

        def carried(node, places)
          call = node.call
          [call.tier, call.argc, place(call.receiver_oid, places), values(call.args, places),
           keywords(node.kwargs, places), returned(node.return, places), raised(node.unwind)]
        end

        def place(oid, places) = oid && places[oid]
        def values(list, places) = list.map { |value| [value.klass, place(value.oid, places)] }

        def keywords(row, places)
          row && [row.tier, row.kw_argc, row.kwargs.map { |kw| [kw.name, kw.klass, place(kw.oid, places)] }]
        end

        def returned(row, places) = row && [row.klass, place(row.oid, places), values(row.elements, places)]
        def raised(row) = row && [row.klass, File.basename(row.file.to_s), row.line, row.missing, row.receiver]

        def through_each(&scenario)
          native, = record(fast: true, through: :native, &scenario)
          other, took_fast = record(fast: true, &scenario)
          [native, other, took_fast]
        end

        def both(&scenario)
          slow, none = record(fast: false, &scenario)
          fast, some = record(fast: true, &scenario)
          expect(none).to eq 0
          [slow, fast, some]
        end

        it "writes nothing of a call made once recording has stopped, by a route it wrote before" do
          trees, = record(fast: true) do |shop|
            shop.each_item(%w[a b c d]) do |item|
              Trace.stop if item == "d"
              shop.lookup(item)
            end
          end

          expect(trees.flatten(1).map { |call| call[1] }).to eq ["FastShop#each_item", *["FastShop#lookup"] * 3]
        end

        shared_examples "adaptive mode" do
          let(:adaptive) { true }

          it "keeps and skips the calls the Ruby path does" do
            slow, fast, = both { |shop| 40.times { shop.errand("tea") } }

            expect(fast).to eq slow
            expect(@gate[true]).to eq @gate[false]
            expect(@gate[true][:skipped]).to be > 400
          end

          it "skips a call to a method that calls nothing as the Ruby path does" do
            slow, fast, = both { |shop| 200.times { shop.checkout(%w[tea milk]) } }

            expect(fast).to eq slow
            expect(@gate[true]).to eq @gate[false]
          end

          it "records a new route to a method that calls nothing, however many calls came before" do
            trees, = record(fast: true) do |shop|
              5000.times { shop.checkout(%w[tea milk]) }
              shop.late
            end

            expect(trees.flatten(1).map { |call| call[1, 2] }).to include(["FastShop#tax", "FastShop#late"])
          end

          it "lets a skipped call through without going into Ruby" do
            asked = 0
            allow(Trace).to receive(:record_before_native).and_wrap_original do |original, *given|
              asked += 1
              original.call(*given)
            end
            record(fast: true) { |shop| 40.times { shop.errand("tea") } }

            expect(asked).to be < 100
          end
        end

        it_behaves_like "adaptive mode"

        describe "a call entered from Ruby" do
          let(:gate) { Novelty.new(resample: 64) }
          let(:state) { State.new }

          before do
            @was = Thread.current[:runtime_analysis_state]
            Thread.current[:runtime_analysis_state] = state
            Native.wrapper.start(1, gate, true)
            Native.wrapper.register(7, true, 0, false, false)
          end

          after do
            Native.wrapper.stop
            Thread.current[:runtime_analysis_state] = @was
          end

          it "has nothing to close outside a tree" do
            expect(Native.wrapper.enter(7, Object.new)).to be_nil
          end

          it "passes on an exception as it is, and refuses anything else" do
            error = RuntimeError.new("the program's own")

            expect { Native.wrapper.pass_on(error) }.to raise_error(error)
            expect { Native.wrapper.pass_on(nil) }.to raise_error(TypeError, "exception object expected")
          end

          it "keeps a route's first call, and skips the repeat by pushing it onto the tree" do
            state.enter(:root)
            route = state.path_hash

            expect(Native.wrapper.enter(7, Object.new)).to be_nil
            expect(state.path_hash).to eq route

            skipped = Native.wrapper.enter(7, Object.new)
            expect(skipped).to equal state
            expect(state.path_hash).not_to eq route

            Native.wrapper.leave(skipped)
            expect(state.path_hash).to eq route
            expect([gate.recorded, gate.skipped]).to eq [1, 1]
          end

          it "tells one receiver class from another" do
            state.enter(:root)
            Native.wrapper.enter(7, Object.new)

            expect(Native.wrapper.enter(7, "a string")).to be_nil
          end

          it "pushes and pops a call in a tree without a local between, kept or skipped" do
            state.enter(:root)
            route = state.path_hash

            2.times do
              Native.wrapper.skip_enter_current(7, Object.new)
              expect(state.path_hash).not_to eq route
              Native.wrapper.skip_leave_current
              expect(state.path_hash).to eq route
            end
            expect([gate.recorded, gate.skipped]).to eq [1, 1]
          end

          it "hands a method it was never told of to Ruby, and gives it a place in a tree all the same" do
            state.enter(:root)
            route = state.path_hash
            handed = Native.stats[:slow]

            expect(Native.wrapper.enter(100_000, Object.new)).to be_nil
            expect(Native.stats[:slow] - handed).to eq 1
            Native.wrapper.skip_enter_current(100_000, Object.new)
            expect(state.path_hash).not_to eq route
          end

          it "leaves a thread that has recorded nothing alone" do
            answers = Thread.new do
              [Native.wrapper.skip_enter_current(7, Object.new), Native.wrapper.skip_leave_current]
            end

            expect(answers.value).to eq [nil, nil]
            expect(state.path_hash).to eq 0
          end

          it "leaves a fiber outside a tree alone" do
            Native.wrapper.skip_enter_current(7, Object.new)
            Native.wrapper.skip_leave_current

            expect(state.path_hash).to eq 0
          end
        end

        describe "Native.testing.caller_line" do
          let(:probe) { Class.new { def inside = Native.testing.caller_line } }

          it "is the line of the call into the method the hook runs in" do
            expect(probe.new.inside).to eq __LINE__
          end

          it "is nil with no method above the hook to have been called" do
            expect(Thread.new(&Native.testing.method(:caller_line)).value).to be_nil
          end
        end

        it "writes the calls the Ruby path writes, and takes the fast way for a call it has seen" do
          slow, fast, took_fast = both { |shop| 20.times { shop.checkout(%w[tea milk]) } }

          expect(fast).to eq slow
          expect(fast.flatten(1).size).to eq 20 * 6
          expect(took_fast).to be > 80
        end

        it "counts each call once, as written by the wrapper or as handed to Ruby" do
          handed_to_ruby = Native.stats[:slow]
          _, took_fast = record(fast: true) { |shop| 20.times { shop.checkout(%w[tea milk]) } }

          expect(took_fast + Native.stats[:slow] - handed_to_ruby).to eq 20 * 6
        end

        it "takes the fast way on every one of two hundred routes" do
          _, took_fast = record(fast: true) { |shop| 10.times { shop.busy("tea") } }
          forced_through_ruby = 4

          expect(took_fast).to be >= (9 * 200) - forced_through_ruby
        end

        describe "a program with thousands of routes" do
          let(:routes) { 1500 }

          before do
            File.write(File.join(app, "crowd.rb"), <<~RUBY)
              class FastShop
                def crowd(item) = [#{Array.new(routes) { |i| "among#{i}(item)" }.join(", ")}]
                #{Array.new(routes) { |i| "def among#{i}(item) = lookup(item)" }.join("\n")}
              end
            RUBY
          end

          after { Native.testing.fast_most = nil }

          def crowded(shop)
            load File.join(app, "crowd.rb")
            4.times { shop.crowd("tea") }
          end

          it "takes the fast way on every one of them" do
            _, took_fast = record(fast: true) { |shop| crowded(shop) }
            forced_through_ruby = 3 * 2 * routes / 512

            expect(took_fast).to be >= (3 * 2 * routes) - forced_through_ruby - 1
          end

          it "sends what it has no room to remember through Ruby, and writes the same rows" do
            Native.testing.fast_most = 1024
            slow, fast, took_fast = both { |shop| crowded(shop) }

            expect(fast).to eq slow
            expect(took_fast).to be_between(1, 3 * 2 * routes / 2)
          end
        end

        it "keeps the tree right when a call raises, and when a block returns out of one" do
          slow, fast, took_fast = both do |shop|
            10.times do
              shop.guarded
              shop.first_size(%w[tea milk])
              shop.checkout(%w[tea])
            end
          end

          expect(fast).to eq slow
          expect(took_fast).to be > 30
        end

        context "when an exception leaves calls that write the raise themselves" do
          let(:tier) { 4 }

          it "sends the exception nothing the program did not" do
            heard = []
            loud = Class.new(StandardError) { define_method(:backtrace) { heard << :backtrace && super() } }
            _, took_fast = record(fast: true) do |shop|
              10.times do
                shop.relay(loud.new("no"))
              rescue loud
                nil
              end
            end

            expect(heard.size).to eq 10
            expect(took_fast).to be >= 9
          end
        end

        it "keeps each fiber's and each thread's calls in their own trees" do
          slow, fast, took_fast = both do |shop|
            5.times { shop.in_fiber(%w[tea milk]) }
            3.times { shop.in_threads(%w[tea milk]) }
          end

          expect(fast).to eq slow
          expect(took_fast).to be > 20
        end

        context "when the system refuses the wrapper memory" do
          after { Native.testing.refuse(:calloc, 0) }

          def refusing(nth)
            Native.testing.refuse(:calloc, nth)
            yield
          ensure
            Native.testing.refuse(:calloc, 0)
          end

          it "writes the rows the Ruby path writes when it has none for the calls it has seen" do
            slow, fast, took_fast = both { |shop| refusing(3) { 6.times { shop.checkout(%w[tea milk]) } } }

            expect(fast).to eq slow
            expect(took_fast).to be_positive
          end

          context "at tier 2" do
            let(:tier) { 2 }

            it "writes the rows the Ruby path writes when it has none for the names of a call's values" do
              slow, fast, took_fast = both do |shop|
                shop.priced("tea", 2)
                refusing(1) { 6.times { shop.priced("tea", 2) } }
              end

              expect(fast).to eq slow
              expect(took_fast).to be_positive
            end
          end
        end

        it "names every call of a route whose definition the sink dropped the first time" do
          sinks = []
          allow(Native.sink).to receive(:open).and_wrap_original do |open, *args|
            open.call(*args).tap { |sink| sinks << sink }
          end

          trees, took_fast = record(fast: true) do |shop|
            shop.tax
            Native.testing.patient = false
            Native.testing.hold_lock(sinks.last, 5_000)
            shop.late
            Native.testing.release_lock
            6.times { shop.late }
          end

          expect(trees.flatten(1).map { |call| call[1] }.uniq.sort).to eq %w[FastShop#late FastShop#tax]
          expect(took_fast).to be_positive
        end
        it "records a forked child's calls in the child's own stream" do
          slow, fast, = both do |shop|
            3.times { shop.checkout(%w[tea]) }
            shop.in_child(%w[tea milk])
          end

          expect(fast).to eq slow
          expect(fast.flatten(1).count { |_step, method, *| method == "FastShop#price" }).to eq 3 + 2
        end

        context "when the recording rotates to a new file" do
          let(:rotate) { { max_trees: 3 } }

          it "writes each file so that it reads by itself" do
            slow, fast, took_fast = both { |shop| 12.times { shop.checkout(%w[tea milk]) } }

            expect(fast).to eq slow
            expect(took_fast).to be > 30
            expect(Dir.children(recording_of(true)).grep(/query_parameters/).size).to be > 2
          end
        end

        [2, 3, 4].each do |level|
          context "at tier #{level}" do
            let(:tier) { level }

            it_behaves_like "adaptive mode"

            it "writes what the Ruby path writes of arguments, keywords, results and raises" do
              slow, fast, took_fast = both { |shop| 6.times { shop.errand("tea") } }

              expect(fast).to eq slow
              expect(took_fast).to be > 5 * 12
            end

            it "keeps each fiber's and each thread's calls in their own trees" do
              slow, fast, took_fast = both do |shop|
                5.times { shop.in_fiber(%w[tea milk]) }
                3.times { shop.in_threads(%w[tea milk]) }
              end

              expect(fast).to eq slow
              expect(took_fast).to be > 20
            end

            it "records a forked child's calls in the child's own stream" do
              slow, fast, = both do |shop|
                3.times { shop.checkout(%w[tea]) }
                shop.in_child(%w[tea milk])
              end

              expect(fast).to eq slow
            end

            context "when the recording rotates to a new file" do
              let(:rotate) { { max_trees: 3 } }

              it "writes each file so that it reads by itself" do
                slow, fast, took_fast = both { |shop| 12.times { shop.errand("tea") } }

                expect(fast).to eq slow
                expect(took_fast).to be > 30
              end
            end
          end
        end

        context "through a wrapper written in Ruby" do
          let(:mechanism) { :ruby }

          it "writes the calls the C wrapper writes, from the same lines" do
            native, ruby, took_fast = through_each { |shop| 20.times { shop.checkout(%w[tea milk]) } }

            expect(ruby).to eq native
            expect(took_fast).to be > 80
          end

          it "writes the calls the Ruby path writes when every call goes through Ruby" do
            slow, fast, took_fast = both { |shop| 20.times { shop.checkout(%w[tea milk]) } }

            expect(fast).to eq slow
            expect(took_fast).to be > 80
          end

          it "keeps the tree right when a call raises, and when a block returns out of one" do
            slow, fast, = both do |shop|
              10.times do
                shop.guarded
                shop.first_size(%w[tea milk])
                shop.checkout(%w[tea])
              end
            end

            expect(fast).to eq slow
          end

          it "keeps each fiber's and each thread's calls in their own trees" do
            slow, fast, = both do |shop|
              5.times { shop.in_fiber(%w[tea milk]) }
              3.times { shop.in_threads(%w[tea milk]) }
            end

            expect(fast).to eq slow
          end

          it_behaves_like "adaptive mode"

          [2, 3, 4].each do |level|
            context "at tier #{level}" do
              let(:tier) { level }

              it "writes what the C wrapper writes of arguments, keywords, results and raises" do
                native, ruby, took_fast = through_each { |shop| 6.times { shop.errand("tea") } }

                expect(ruby).to eq native
                expect(took_fast).to be > 5 * 12
              end

              it "writes what the Ruby path writes of arguments, keywords, results and raises" do
                slow, fast, = both { |shop| 6.times { shop.errand("tea") } }

                expect(fast).to eq slow
              end

              it_behaves_like "adaptive mode"
            end
          end
        end

        context "through the pure mechanism" do
          let(:mechanism) { :pure }

          it "writes the calls the C wrapper writes, from the same lines" do
            native, pure, = through_each { |shop| 20.times { shop.checkout(%w[tea milk]) } }

            expect(pure).to eq native
          end

          it "keeps the tree right when a call raises, and when a block returns out of one" do
            native, pure, = through_each do |shop|
              10.times do
                shop.guarded
                shop.first_size(%w[tea milk])
                shop.checkout(%w[tea])
              end
            end

            expect(pure).to eq native
          end

          [2, 3, 4].each do |level|
            context "at tier #{level}" do
              let(:tier) { level }

              it "writes what the C wrapper writes of arguments, keywords, results and raises" do
                native, pure, = through_each { |shop| 6.times { shop.errand("tea") } }

                expect(pure).to eq native
              end
            end
          end

          context "in adaptive mode" do
            let(:adaptive) { true }

            it "keeps and skips the calls the C wrapper does" do
              native, pure, = through_each { |shop| 40.times { shop.errand("tea") } }

              expect(pure).to eq native
            end
          end
        end

        describe "a call from further down its file than the wrapper has room to remember" do
          before do
            File.write(File.join(app, "far.rb"),
                       "#{"\n" * 600_000}class FastShop\n  def far(item) = lookup(item)\nend\n")
          end

          it "goes through Ruby every time, and is recorded with its line" do
            slow, fast, took_fast = both do |shop|
              load File.join(app, "far.rb")
              5.times { shop.far("tea") }
            end
            lines = fast.flatten(1).select { |_step, method, *| method == "FastShop#lookup" }.map { |call| call[4] }

            expect(fast).to eq slow
            expect(lines).to eq [600_002] * 5
            expect(took_fast).to eq 0
          end
        end

        shared_examples "a method with no Ruby above it" do
          it "is recorded as the Ruby path records it" do
            slow, fast, = both { |shop| Thread.new(shop, &:again.to_proc >> :again.to_proc >> :again.to_proc).join }

            expect(fast).to eq slow
            expect(fast.flatten(1).map { |call| call[1] }).to eq ["FastShop#again"] * 3
          end
        end

        it_behaves_like "a method with no Ruby above it"

        context "through a wrapper written in Ruby" do
          let(:mechanism) { :ruby }

          it_behaves_like "a method with no Ruby above it"

          it "ends a tree without going into Ruby, when no request is held" do
            asked = 0
            allow(Trace).to receive(:tree_ended).and_wrap_original do |original, error|
              asked += 1
              original.call(error)
            end
            record(fast: true) { |shop| 3.times { shop.tax } }

            expect(asked).to eq 0
          end
        end

        context "at tier 2, with more names than a stream's table has room for near each other" do
          let(:tier) { 2 }
          let(:names) { Array.new(3_000) { |n| :"option_#{n}" } }

          it "names every keyword as the Ruby path does, and stores the first sixteen of a call's" do
            slow, fast, took_fast = both do |shop|
              2.times { names.each_slice(20) { |some| shop.passing("tea", **some.to_h { |name| [name, 1] }) } }
            end
            stored = fast.flatten(1).select { |_step, method, *| method == "FastShop#options" }
                         .flat_map { |call| call[9][2].map(&:first) }

            expect(fast).to eq slow
            expect(stored).to match_array(names.each_slice(20).flat_map { |some| some.first(16).map(&:to_s) } * 2)
            expect(took_fast).to be >= 290
          end
        end

        context "at tier 2, with a keyword Ruby wrote on a route's first call and the wrapper on the next" do
          let(:tier) { 2 }

          def rows_of(recording)
            Query.segments(recording).flat_map { |path| File.readlines(path) }
          end

          def dictionary_of(recording)
            dict = Recording.opcode(:dict)
            rows_of(recording).map { |row| JSON.parse(row) }.select { |row| row.first == dict }.map(&:last)
          end

          it "defines the keyword's name once in the segment's dictionary" do
            _, took_fast = record(fast: true) { |shop| 3.times { shop.passing("tea", loud: true) } }

            expect(took_fast).to be >= 1
            expect(dictionary_of(recording_of(true)).count("loud")).to eq 1
          end
        end

        context "at tier 2, with more names than the wrapper will keep" do
          let(:tier) { 2 }
          let(:names) { Array.new(18_000) { |n| :"flag_#{n}" } }

          it "asks Ruby for the rest each time, and names every keyword as the Ruby path does", :stress do
            slow, fast, took_fast = both do |shop|
              names.each_slice(16) { |some| shop.passing("tea", **some.to_h { |name| [name, 1] }) }
            end
            named = fast.flatten(1).select { |_step, method, *| method == "FastShop#options" }
                        .flat_map { |call| call[9][2].map(&:first) }

            expect(fast).to eq slow
            expect(named).to match_array(names.map(&:to_s))
            expect(took_fast).to be >= 1_100
          end
        end

        describe "the object ids of numbers and symbols, which Ruby makes from their values" do
          let(:tier) { 3 }
          let(:immediates) { [2500, 1.5, :refunded, (2**62) - 1, -(2**62)] }

          def object_ids(recording)
            Query.load(recording).trees.flat_map(&:nodes).flat_map do |node|
              [node.call.receiver_oid, *node.call.args.map(&:oid), *keyword_ids(node.kwargs), *return_ids(node.return)]
            end
          end

          def keyword_ids(row) = row ? row.kwargs.map(&:oid) : []
          def return_ids(row) = row ? [row.oid, *row.elements.map(&:oid)] : []

          def pass_values(shop)
            immediates.each { |value| shop.echo(value) }
            shop.many(*immediates)
            shop.options("tea", loud: 2500, rest: 1.5)
          end

          %i[native ruby pure].each do |through|
            [true, false].each do |fast|
              it "writes none of them through the #{through} wrapper#{" by the fast path" if fast}" do
                record(fast: fast, through: through) { |shop| 3.times { pass_values(shop) } }

                expect(object_ids(recording_of(fast, through))).not_to include(*immediates.map(&:object_id))
              end
            end
          end

          it "takes the largest numbers by the fast path as often as small ones, and writes what Ruby writes" do
            slow, fast, took_fast = both { |shop| 6.times { shop.large((2**62) - 1, -(2**62)) } }
            _small, took_small = record(fast: true, through: :native) { |shop| 6.times { shop.large(1, -1) } }

            expect(fast).to eq slow
            expect(took_fast).to eq took_small
          end
        end

        describe "a process whose tree numbers pass a thousand million" do
          let(:tier) { 3 }
          let(:errands) { ->(shop) { 6.times { shop.errand("tea") } } }

          before { @next_tree = State.new.enter(:probe).first }
          after { Native.testing.tree_number = @next_tree }

          def tree_numbers(recording)
            rows = Dir[File.join(recording, "query_parameters.json.*")].flat_map { |file| File.readlines(file) }
            rows.map { |line| JSON.parse(line) }.select { |row| row.first == 7 }.map { |row| row[1] }.uniq
          end

          %i[native ruby].each do |wrapper|
            it "writes what it wrote before them, through the #{wrapper} wrapper" do
              below, = record(fast: true, through: wrapper, &errands)
              FileUtils.rm_rf(recording_of(true, wrapper))
              Native.testing.tree_number = (2**30) - 4
              across, took_fast = record(fast: true, through: wrapper, &errands)
              numbers = tree_numbers(recording_of(true, wrapper))

              expect(across).to eq below
              expect(numbers.partition { |number| number < 2**30 }.map(&:size)).to eq [3, 3]
              expect(took_fast).to be > 5 * 12
            end
          end
        end

        describe "the ivars a call wrote" do
          let(:tier) { 3 }

          def rows_of(recording, name)
            opcode = Recording.opcode(name)
            Query.segments(recording).flat_map { |path| File.readlines(path) }.map { |row| JSON.parse(row) }
                 .select { |row| row.first == opcode }
          end

          def named(recording)
            rows_of(recording, :dict).to_h { |_, id, string| [id, string] }
          end

          def ivars(recording)
            dict = named(recording)
            rows_of(recording, :ivars).map do |(_, tree, step, _tier, count, *triples)|
              [tree, step, count, triples.each_slice(3).map { |name, klass, oid| [dict[name], dict[klass], oid] }]
            end
          end

          def returned_oids(recording)
            rows_of(recording, :return).to_h { |_, tree, step, _klass, oid| [[tree, step], oid] }
          end

          context "with record_ivars on" do
            let(:record_ivars) { true }

            it "writes each ivar's name, class and object id after a repeated call returns" do
              _, took_fast = record(fast: true) { |shop| shop.stashing(%w[tea milk coffee]) }
              rows = ivars(recording_of(true))
              returned = returned_oids(recording_of(true))

              expect(took_fast).to be >= 2
              expect(rows.size).to be >= 2
              rows.each do |tree, step, count, values|
                expect(count).to eq 2
                expect(values).to eq [["@kept", "String", returned.fetch([tree, step])],
                                      ["@gone", "NilClass", nil.object_id]]
              end
            end

            it "writes nothing for a method that writes no ivars" do
              record(fast: true) { |shop| shop.checkout(%w[tea milk coffee]) }

              expect(ivars(recording_of(true))).to be_empty
            end

            it "records a method that has no source to read, with no error inside the recorder" do
              trees, = record(fast: true) { |shop| shop.lefts(%w[tea milk]) }

              expect(trees.flatten(1).map { |call| call[1] }).to include("FastShop::Pair#left")
              expect(RuntimeAnalysis.stats[:errors].to_i).to eq 0
            end

            it "writes nothing for a memoising reader, whose RETURN row has the ivar's value" do
              _, took_fast = record(fast: true) { |shop| shop.remembering(%w[tea milk coffee]) }

              expect(took_fast).to be >= 2
              expect(ivars(recording_of(true))).to be_empty
            end
          end

          it "writes nothing with record_ivars off" do
            record(fast: true) { |shop| shop.stashing(%w[tea milk coffee]) }

            expect(ivars(recording_of(true))).to be_empty
          end
        end

        it "goes back through Ruby for a method that has been redefined" do
          _, took_fast = record(fast: true) do |shop|
            5.times { shop.checkout(%w[tea]) }
            File.write(File.join(app, "tax.rb"), "#{"\n" * 39}class FastShop\n  def tax = 4\nend\n")
            load File.join(app, "tax.rb")
            5.times { shop.checkout(%w[tea]) }
          end
          lines = trees(recording_of(true)).flatten(1).select { |_step, method, *| method == "FastShop#tax" }

          defined_at = File.read(Dir[File.join(recording_of(true), "query_parameters.json.*")].first).lines
                           .map { |row| JSON.parse(row) }.select { |row| row.first == 6 }.map { |row| row[7] }

          expect(lines.size).to eq 10
          expect(defined_at.tally[41]).to eq 1
          expect(took_fast).to be > 10
        end
      end
    end
  end
end
