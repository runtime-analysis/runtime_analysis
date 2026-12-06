# frozen_string_literal: true

require "support/held_models"
require "singleton"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      RSpec.shared_examples "finding where a nil was set in the request" do
        include_context "with models recorded in a held request"

        let(:models) do
          {
            "profile" => <<~RUBY, "card" => <<~RUBY, "page" => <<~RUBY, "note" => <<~RUBY, "naming" => <<~RUBY
              class Profile
                attr_accessor :nickname
                attr_reader :region, :seen

                def initialize(nickname = "sam", plan: "free", region: nil)
                  @nickname = nickname
                  @plan = plan
                  @region = region
                end

                def plan = @plan

                def wipe
                  @nickname = nil
                end

                def rename(to)
                  @nickname = to if to
                end

                def label_as(to)
                  @nickname = to
                end

                def relabel(to)
                  if to
                    @nickname = to
                  else
                    @nickname = nil
                  end
                end

                def reset(to)
                  @nickname = to
                  raise ArgumentError, "no reset"
                end

                def touch; end

                def restamp(to)
                  @nickname = to
                  @nickname = nil if to == "void"
                end

                def refresh
                  @nickname = touch
                end

                def blank(flag)
                  @nickname = nil if flag
                end

                def void(flag)
                  @nickname = nil
                  @nickname = "void" if flag
                end
              end

              class Member < Profile
                def initialize(nickname)
                  super
                end
              end
            RUBY
              class Card
                attr_accessor :label

                def shown = label
              end

              class Badge
                attr_accessor :text

                def stamp(text, note)
                  @text = text
                end

                def note(text, note)
                  @text = note
                end
              end
            RUBY
              class Page
                def title(profile) = profile.nickname.upcase
                def plan(profile) = profile.plan.upcase
                def region(profile) = profile.region.upcase
                def seen(profile) = profile.seen.upcase

                def badge(profile)
                  card = Card.new
                  card.label = profile.nickname
                  badge = Badge.new
                  badge.text = card.label
                  badge.text.upcase
                end

                def carry(profile)
                  card = Card.new
                  card.label = profile.nickname
                  card.label.upcase
                end

                def rebuilt(profile) = Profile.new(profile.nickname).nickname.upcase

                def footer
                  @footer.strip
                end

                def clear
                  @footer = nil
                end

                def glimpse(profile)
                  card = Card.new
                  card.label = profile.seen
                  card.label.upcase
                end

                def wiped
                  emptied
                  @footer.strip
                end

                def emptied
                  @footer = nil
                  true
                end

                def mixed(loose)
                  card = Card.new
                  card.label = nil
                  card.label
                  badge = Badge.new
                  badge.text = loose.label
                  badge.text.upcase
                end

                def stamped(profile)
                  badge = Badge.new
                  badge.stamp(profile.nickname, profile.seen)
                  badge.text.upcase
                end

                def labelled(first, second)
                  badge = Badge.new
                  badge.stamp(first.label, second.label)
                  badge.text.upcase
                end

                def noted(first, second)
                  badge = Badge.new
                  badge.note(first.label, second.label)
                  badge.text.upcase
                end

                def inlined(card)
                  badge = Badge.new
                  label = card.label; badge.text = label
                  badge.text.upcase
                end

                def shown(card)
                  badge = Badge.new
                  badge.text = card.shown
                  badge.text.upcase
                end

                def stamped_footer(text) = @footer.strip + text.to_s

                def passed_on(profile) = profile.nickname
                def relayed(profile) = passed_on(profile).upcase
              end
            RUBY
              class Note
                attr_reader :text

                def initialize(text = nil)
                  @text = text
                end
              end

              class Ledger
                attr_reader :total

                def initialize(a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, total = nil)
                  @total = total
                end
              end

              class Settings
                include Singleton

                def banner = @banner.strip

                class Theme
                  def repaint = @banner = "plain"
                end
              end

              class Poster
                def paint = @banner = "bold"
              end

              class Reader
                def text(note) = note.text.upcase
                def total(ledger) = ledger.total.upcase
                def memo(memo) = memo.text.upcase
                def tone(memo) = memo.tone.upcase
              end

              class Memo
                attr_reader :text, :tone

                def initialize(text = self.class.blank, tone = nil)
                  @text = text
                  @tone = tone
                end

                def self.blank = nil
              end
            RUBY
              class Lookup
                def self.code(key) = nil
                def plain = nil
                def self.open_code = secret_code
                def self.secret_code = nil
                private_class_method :secret_code
              end

              class Odd < Class.new(Lookup) { def self.odd = nil }
              end

              class Special < Lookup
              end

              module Finders
                def lookup(key) = nil
              end

              class Catalogue
                extend Finders
                include Module.new { def unnamed = nil }
                extend Module.new { def search(key) = nil }
              end

              class Desk
                def code = Special.code(1).upcase
                def plain = Special.new.plain.upcase
                def lookup = Catalogue.lookup(1).upcase
                def hidden = Special.open_code.upcase
                def odd = Odd.odd.upcase
                def unnamed = Catalogue.new.unnamed.upcase

                def gone = nil

                def vanishing
                  found = gone
                  self.class.send(:remove_method, :gone)
                  found.upcase
                end
                def self.blank = Class.new { def title = @title.strip }
                def self.mute = Class.new { def self.display = nil }
                def muted = Desk.mute.display.upcase
                def nameless_lookup = Catalogue.search(1).upcase
                def relayed(profile) = (profile.nickname.upcase rescue raise(ArgumentError, "no nickname"))
                def delegated = (@target.strip rescue raise(ArgumentError, "no target"))
              end
            RUBY
          }
        end

        let(:page) { fx[:Page].new }
        let(:spec) { __FILE__ }

        def at(line) = "#{spec}:#{line}"

        it "names the writer call that set this object's attribute to nil, and where it was made" do
          found = origin do
            profile = fx[:Profile].new
            profile.nickname = nil
            page.title(profile)
          end

          expect(found).to include(
            kind: "set_in_request",
            because: "the same #{space}::Profile had `nickname=` called with nil at #{at(__LINE__ - 6)}",
            origin: { file: spec, line: __LINE__ - 7, reason: "`nickname=` called with nil" }
          )
          expect(found[:sentence]).to start_with "`upcase` was called on nil returned by #{space}::Profile#nickname"
          expect(found).not_to include(:set_through, :candidates, :held_in)
        end

        it "leaves what was done to another object out of it" do
          found = origin do
            profile = fx[:Profile].new(nil)
            other = fx[:Profile].new(plan: "paid")
            other.nickname = nil
            begin
              other.reset(nil)
            rescue ArgumentError
              nil
            end
            page.title(profile)
          end

          expect(found[:because]).to eq(
            "the same #{space}::Profile was built with nil for `nickname` at #{at(__LINE__ - 12)}"
          )
        end

        it "leaves out what was done to the object after the nil was read" do
          found = Trace.request("GET /report") do
            profile = fx[:Profile].new(nil)
            page.plan(profile)
            begin
              page.title(profile)
            rescue NoMethodError => e
              profile.nickname = nil
              page.clear
              Trace.nil_origin(e, root: @dir)
            end
          end

          expect(found[:because]).to eq(
            "the same #{space}::Profile was built with nil for `nickname` at #{at(__LINE__ - 12)}"
          )
        end

        it "leaves out what was done to the object that raised after it raised" do
          found = Trace.request("GET /report") do
            page.footer
          rescue NoMethodError => e
            page.clear
            Trace.nil_origin(e, root: @dir)
          end

          expect(found).to include(held_in: "@footer")
          expect(found).not_to include(:kind, :candidates)
        end

        it "counts what the method that raised did to its own object before it raised" do
          found = origin { page.wiped }

          expect(found[:candidates]).to eq ["#{space}::Page#emptied assigns nil to @footer (app/models/page.rb:44), " \
                                            "and ran on this object at app/models/page.rb:39"]
        end

        it "names a constructor that was given nil for the attribute by keyword" do
          found = origin { page.plan(fx[:Profile].new(plan: nil)) }

          expect(found).to include(
            kind: "set_in_request",
            because: "the same #{space}::Profile was built with nil for `plan` at #{at(__LINE__ - 4)}",
            origin: { file: spec, line: __LINE__ - 5, reason: "built with nil for `plan`" }
          )
        end

        it "names a constructor that was not given the attribute, when leaving it out gives nil" do
          found = origin { page.region(fx[:Profile].new) }

          expect(found[:because]).to eq(
            "the same #{space}::Profile was built without `region`, which defaults to nil, at #{at(__LINE__ - 3)}"
          )
          expect(found[:origin]).to eq(file: spec, line: __LINE__ - 5,
                                       reason: "built without `region`, which defaults to nil")
        end

        it "names a constructor that was not given a positional argument, when leaving it out gives nil" do
          found = origin { fx[:Reader].new.text(fx[:Note].new) }

          expect(found[:because]).to eq(
            "the same #{space}::Note was built without `text`, which defaults to nil, at #{at(__LINE__ - 3)}"
          )
        end

        it "names a method that always assigns the attribute from what it was called with" do
          found = origin do
            profile = fx[:Profile].new
            profile.label_as(nil)
            page.title(profile)
          end

          expect(found).to include(
            because: "the same #{space}::Profile had `label_as` called with nil for `to` at #{at(__LINE__ - 5)}",
            origin: { file: spec, line: __LINE__ - 6, reason: "`label_as` called with nil for `to`" }
          )
        end

        it "passes over an earlier read of the attribute, and a method with nothing in it" do
          found = origin do
            profile = fx[:Profile].new
            profile.nickname = nil
            profile.nickname
            profile.touch
            page.title(profile)
          end

          expect(found[:because]).to end_with "had `nickname=` called with nil at #{at(__LINE__ - 6)}"
        end

        it "takes the latest call that set it" do
          found = origin do
            profile = fx[:Profile].new(nil)
            profile.nickname = "pat"
            profile.nickname = nil
            page.title(profile)
          end

          expect(found[:because]).to end_with "had `nickname=` called with nil at #{at(__LINE__ - 4)}"
        end

        it "follows a nil handed on through two objects back to where it was first set" do
          found = origin do
            profile = fx[:Profile].new
            profile.nickname = nil
            page.badge(profile)
          end

          expect(found).to include(
            kind: "set_in_request",
            because: "the same #{space}::Badge had `text=` called with nil at app/models/page.rb:12",
            set_through: ["#{space}::Badge had `text=` called with nil at app/models/page.rb:12",
                          "#{space}::Card had `label=` called with nil at app/models/page.rb:10",
                          "#{space}::Profile had `nickname=` called with nil at #{at(__LINE__ - 9)}"],
            origin: { file: spec, line: __LINE__ - 10, reason: "`nickname=` called with nil" }
          )
        end

        it "follows the call of that name on the line, of two that returned nil there" do
          found = origin do
            profile = fx[:Profile].new
            profile.nickname = nil
            page.stamped(profile)
          end

          expect(found[:set_through].last)
            .to eq "#{space}::Profile had `nickname=` called with nil at #{at(__LINE__ - 5)}"
        end

        it "follows the call on the line that returned nil, and the last when two did" do
          one_nil = origin do
            blank = fx[:Card].new
            blank.label = nil
            full = fx[:Card].new
            full.label = "gold"
            page.labelled(blank, full)
          end
          both_nil = origin do
            blank = fx[:Card].new
            blank.label = nil
            other = fx[:Card].new
            other.label = nil
            page.noted(blank, other)
          end

          expect(one_nil[:set_through].last).to eq "#{space}::Card had `label=` called with nil at #{at(__LINE__ - 13)}"
          expect(both_nil[:set_through].last).to eq "#{space}::Card had `label=` called with nil at #{at(__LINE__ - 5)}"
        end

        it "follows the call that handed the nil on down to the call it came up from" do
          found = origin do
            blank = fx[:Card].new
            blank.label = nil
            page.shown(blank)
          end

          expect(found[:set_through].last).to eq "#{space}::Card had `label=` called with nil at #{at(__LINE__ - 4)}"
        end

        it "does not follow a call of that name made on another line, or a local variable" do
          loose = Struct.new(:label).new(nil)
          inlined = origin do
            blank = fx[:Card].new
            blank.label = nil
            page.inlined(blank)
          end

          [origin { page.mixed(loose) }, inlined].each do |found|
            expect(found[:because]).to start_with "the same #{space}::Badge had `text=` called with nil"
            expect(found).not_to include(:set_through)
          end
        end

        it "follows a nil that a constructor was handed" do
          found = origin do
            profile = fx[:Profile].new
            profile.nickname = nil
            page.rebuilt(profile)
          end

          expect(found[:set_through]).to eq [
            "#{space}::Profile was built with nil for `nickname` at app/models/page.rb:22",
            "#{space}::Profile had `nickname=` called with nil at #{at(__LINE__ - 6)}"
          ]
        end

        it "lists a method that assigns the variable itself as a candidate, and says what its source says" do
          found = origin do
            profile = fx[:Profile].new
            profile.wipe
            page.title(profile)
          end

          expect(found).to include(
            kind: "set_in_request",
            candidates: ["#{space}::Profile#wipe assigns nil to @nickname (app/models/profile.rb:15), " \
                         "and ran on this object at #{at(__LINE__ - 7)}"],
            origin: { file: "app/models/profile.rb", line: 15,
                      reason: "#{space}::Profile#wipe assigns nil to @nickname" }
          )
          expect(found).not_to include(:because)
        end

        it "gives no one line when two candidates ran, when the one assigns something worked out, or may not assign" do
          twice = origin do
            profile = fx[:Profile].new
            profile.void(false)
            page.title(profile)
          end
          worked_out = origin do
            profile = fx[:Profile].new
            profile.refresh
            page.title(profile)
          end
          skipped = origin do
            profile = fx[:Profile].new
            profile.blank(true)
            page.title(profile)
          end

          expect(twice[:candidates].size).to eq 2
          expect(worked_out[:candidates]).to eq [
            "#{space}::Profile#refresh assigns @nickname (app/models/profile.rb:47), " \
            "and ran on this object at #{at(__LINE__ - 12)}"
          ]
          expect(skipped[:candidates].size).to eq 1
          expect(skipped[:candidates].first).to start_with "#{space}::Profile#blank assigns nil to @nickname"
          expect([twice, worked_out, skipped]).to all(include(kind: "set_in_request"))
          [twice, worked_out, skipped].each { |found| expect(found).not_to include(:origin, :because) }
        end

        it "lists the five candidates nearest the error" do
          found = origin do
            profile = fx[:Profile].new(nil)
            6.times { profile.rename(nil) }
            page.title(profile)
          end

          expect(found[:candidates].size).to eq 5
        end

        it "stops at the call that set the nil when the object it came from never had it assigned" do
          found = origin { page.glimpse(fx[:Profile].new) }

          expect(found).to include(
            because: "the same #{space}::Card had `label=` called with nil at app/models/page.rb:34"
          )
          expect(found).not_to include(:candidates, :set_through)
        end

        it "lists the candidates behind a nil that a call then handed on" do
          found = origin do
            profile = fx[:Profile].new
            profile.wipe
            page.carry(profile)
          end

          expect(found).to include(
            because: "the same #{space}::Card had `label=` called with nil at app/models/page.rb:18",
            origin: { file: "app/models/page.rb", line: 18, reason: "`label=` called with nil" },
            candidates: ["#{space}::Profile#wipe assigns nil to @nickname (app/models/profile.rb:15), " \
                         "and ran on this object at #{at(__LINE__ - 8)}"]
          )
        end

        it "keeps a call that set nil as a candidate when a later method may have assigned it again" do
          found = origin do
            profile = fx[:Profile].new
            profile.nickname = nil
            profile.rename(nil)
            page.title(profile)
          end

          expect(found[:candidates]).to eq [
            "#{space}::Profile#rename assigns @nickname (app/models/profile.rb:19), " \
            "and ran on this object at #{at(__LINE__ - 6)}",
            "`nickname=` was called with nil at #{at(__LINE__ - 8)}"
          ]
          expect(found).not_to include(:origin)
        end

        it "keeps a constructor that was given nil as a candidate under a method that may have assigned it again" do
          found = origin do
            profile = fx[:Profile].new(nil)
            profile.rename(nil)
            page.title(profile)
          end

          expect(found[:candidates]).to eq [
            "#{space}::Profile#rename assigns @nickname (app/models/profile.rb:19), " \
            "and ran on this object at #{at(__LINE__ - 6)}",
            "it was built with nil for `nickname` at #{at(__LINE__ - 8)}"
          ]
        end

        it "lists each assignment of a method that assigns the variable in two places" do
          found = origin do
            profile = fx[:Profile].new
            profile.relabel(nil)
            page.title(profile)
          end

          expect(found[:candidates]).to eq [
            "#{space}::Profile#relabel assigns @nickname (app/models/profile.rb:28), " \
            "and ran on this object at #{at(__LINE__ - 6)}",
            "#{space}::Profile#relabel assigns nil to @nickname (app/models/profile.rb:30), " \
            "and ran on this object at #{at(__LINE__ - 8)}"
          ]
          expect(found).not_to include(:because, :origin)
        end

        it "does not take a call that raised to have set what it was given" do
          found = origin do
            profile = fx[:Profile].new
            begin
              profile.reset(nil)
            rescue ArgumentError
              nil
            end
            page.title(profile)
          end

          expect(found[:candidates]).to eq [
            "#{space}::Profile#reset assigns @nickname (app/models/profile.rb:35), " \
            "and ran on this object at #{at(__LINE__ - 9)}"
          ]
          expect(found).not_to include(:because)
        end

        it "lists every assignment of a method that assigns the variable twice, whatever it was called with" do
          found = origin do
            profile = fx[:Profile].new(nil)
            profile.restamp(nil)
            page.title(profile)
          end

          expect(found[:candidates]).to eq [
            "#{space}::Profile#restamp assigns @nickname (app/models/profile.rb:42), " \
            "and ran on this object at #{at(__LINE__ - 6)}",
            "#{space}::Profile#restamp assigns nil to @nickname (app/models/profile.rb:43), " \
            "and ran on this object at #{at(__LINE__ - 8)}"
          ]
          expect(found).not_to include(:because, :origin)
        end

        it "names a constructor that was given none of its arguments for the second, when leaving it out gives nil" do
          found = origin { fx[:Reader].new.tone(fx[:Memo].new) }

          expect(found[:because]).to eq(
            "the same #{space}::Memo was built without `tone`, which defaults to nil, at #{at(__LINE__ - 3)}"
          )
        end

        it "lists a constructor as a candidate when what leaving its argument out gives is worked out" do
          found = origin { fx[:Reader].new.memo(fx[:Memo].new) }

          expect(found[:candidates]).to eq [
            "#{space}::Memo#initialize assigns @text (app/models/note.rb:43), " \
            "and ran on this object at #{at(__LINE__ - 4)}"
          ]
          expect(found).not_to include(:because)
        end

        it "does not say what a seventeenth argument was, which a row has no room for" do
          found = origin { fx[:Reader].new.total(fx[:Ledger].new(*Array.new(16, 1), nil)) }

          expect(found[:candidates]).to eq [
            "#{space}::Ledger#initialize assigns @total (app/models/note.rb:14), " \
            "and ran on this object at #{at(__LINE__ - 4)}"
          ]
          expect(found).not_to include(:because)
        end

        it "lists a candidate that ran on an object built before the request" do
          profile = fx[:Profile].new(nil)
          found = origin do
            profile.rename(nil)
            page.title(profile)
          end

          expect(found).to include(
            kind: "set_in_request",
            candidates: ["#{space}::Profile#rename assigns @nickname (app/models/profile.rb:19), " \
                         "and ran on this object at #{at(__LINE__ - 7)}"]
          )
        end

        it "finds the assignment behind an instance variable read on the line that raised" do
          found = origin do
            page.clear
            page.footer
          end

          expect(found[:sentence]).to eq "`strip` was called on nil held in @footer, in #{space}::Page#footer, " \
                                         "during GET /report"
          expect(found).to include(
            kind: "set_in_request",
            candidates: ["#{space}::Page#clear assigns nil to @footer (app/models/page.rb:29), " \
                         "and ran on this object at #{at(__LINE__ - 9)}"]
          )
        end

        it "reads the variable of the call the nil came up from, under one that only passed it on" do
          found = origin { page.relayed(fx[:Profile].new(nil)) }

          expect(found[:because]).to eq(
            "the same #{space}::Profile was built with nil for `nickname` at #{at(__LINE__ - 3)}"
          )
        end

        it "says where an object was built by where its class was asked for one, under a parent's constructor" do
          found = origin { page.seen(fx[:Member].new("sam")) }

          expect(found[:because]).to start_with "the same #{space}::Member was built at #{at(__LINE__ - 2)}, "
        end

        it "says the variable the raising line read, and not an argument that was nil beside it" do
          found = origin { page.stamped_footer(nil) }

          expect(found[:sentence]).to eq "`strip` was called on nil held in @footer, " \
                                         "in #{space}::Page#stamped_footer, " \
                                         "during GET /report"
          expect(found).to include(held_in: "@footer")
          expect(found).not_to include(:passed_through)
        end

        it "says an object built in the request never had the variable assigned" do
          found = origin { page.seen(fx[:Profile].new) }

          expect(found).to include(
            kind: "never_assigned",
            because: "the same #{space}::Profile was built at #{at(__LINE__ - 4)}, " \
                     "and no recorded method that ran on it assigns @seen"
          )
        end

        it "says an object whose constructor is its parent's, and recorded, was not built in this request" do
          heir = Class.new(fx[:Profile])
          fx.const_set(:Heir, heir)
          profile = heir.new(nil)
          found = origin do
            profile.plan
            page.title(profile)
          end

          expect(found).to include(kind: "process_memory",
                                   because: "this request has no call that built this #{space}::Heir")
        end

        it "says an object with a recorded constructor was not built in this request" do
          profile = fx[:Profile].new(nil)
          found = origin do
            profile.plan
            page.title(profile)
          end

          expect(found).to include(kind: "process_memory",
                                   because: "this request has no call that built this #{space}::Profile")
        end

        it "says a controller, built for each request, never had the variable assigned, and what would have" do
          allow(Lifetime).to receive(:of).and_return(:request)
          file = File.join(@dir, "app/models/page.rb")
          added = "  before_action :set_footer, only: %i[show]\n\n  def set_footer\n    @footer = 1\n  end\n" \
                  "end\nend\n"
          File.write(file, File.read(file).delete_suffix("end\nend\n") + added)
          found = origin { page.footer }

          expect(found).to include(
            kind: "never_assigned",
            because: "this #{space}::Page is built for each request, " \
                     "and no recorded method that ran on it assigns @footer",
            candidates: ["#{space}::Page#clear assigns @footer (app/models/page.rb:29) and did not run in this request",
                         "#{space}::Page#emptied assigns @footer (app/models/page.rb:44) " \
                         "and did not run in this request",
                         "#{space}::Page#set_footer assigns @footer (app/models/page.rb:94) " \
                         "and did not run in this request"]
          )
          expect(found).not_to include(:origin)
        end

        it "says an object built once for the process had no call assign the variable in this request" do
          allow(Lifetime).to receive(:of).and_return(:process)
          found = origin { page.footer }

          expect(found).to include(
            kind: "process_memory",
            because: "this #{space}::Page is built once for the process, and no call of this request assigned @footer"
          )
        end

        it "says a Singleton had no call assign the variable in this request, with no candidate when no method does" do
          found = origin { fx[:Settings].instance.banner }

          expect(found).to include(
            kind: "process_memory",
            because: "this #{space}::Settings is built once for the process, " \
                     "and no call of this request assigned @banner"
          )
          expect(found).not_to include(:candidates, :origin)
        end

        def load_model(name, source)
          File.write(model_file(name), "module #{space}\n#{source}end\n")
          load model_file(name)
        end

        it "points at the one method that assigns a Singleton's variable, which did not run" do
          load_model("console", <<~RUBY)
            class Console
              include Singleton

              def banner = @banner.strip

              def open
                @banner = "open"
              end

              def close
                @shut = true
              end

              attr_reader :motd

              def loud = motd.upcase
            end
          RUBY
          expect(origin { fx[:Console].instance.loud }).to include(
            kind: "process_memory",
            because: "this #{space}::Console is built once for the process, and no call of this request assigned @motd"
          )
          found = origin { fx[:Console].instance.banner }

          expect(found).to include(
            kind: "process_memory",
            candidates: ["#{space}::Console#open assigns @banner (app/models/console.rb:8) " \
                         "and did not run in this request"],
            origin: { file: "app/models/console.rb", line: 8, reason: "open did not run" }
          )
        end

        it "lists five of the methods that assign a variable and did not run, and points at none of them" do
          setters = %w[one two three four five six].map { |name| "  def #{name} = @banner = :#{name}\n" }
          load_model("board", "class Board\n  include Singleton\n\n  def banner = @banner.strip\n#{setters.join}end\n")
          found = origin { fx[:Board].instance.banner }

          expect(found[:candidates].size).to eq 5
          expect(found[:candidates].last).to start_with "#{space}::Board#five assigns @banner"
          expect(found).not_to include(:origin)
        end

        it "points at the callback that did not run the one method that assigns a controller's variable" do
          stub_const("AbstractController::Base", Class.new { def self.before_action(*) = nil })
          File.write(model_file("screens"), <<~RUBY)
            module #{space}
              class ScreensController < ::AbstractController::Base
                before_action { @seen = true }
                before_action :set_banner, only: %i[show]

                def index = @banner.strip

                def set_banner
                  @banner = "open"
                end
              end
            end
          RUBY
          load model_file("screens")
          found = origin { fx[:ScreensController].new.index }

          expect(found).to include(
            kind: "never_assigned",
            because: "this #{space}::ScreensController is built for each request, " \
                     "and no recorded method that ran on it assigns @banner",
            candidates: ["#{space}::ScreensController#set_banner assigns @banner (app/models/screens.rb:9) " \
                         "and did not run in this request"],
            origin: { file: "app/models/screens.rb", line: 4,
                      reason: "`before_action :set_banner, only: %i[show]` did not run set_banner" }
          )
        end

        it "claims nothing of an object whose building leaves no call" do
          card = fx[:Card].new
          found = origin { card.label.upcase }

          expect(found).not_to include(:kind, :because, :candidates)
        end

        it "claims nothing when a call gave the attribute a value after the nil" do
          found = origin do
            profile = fx[:Profile].new("sam")
            profile.instance_variable_set(:@nickname, nil)
            page.title(profile)
          end

          expect(found).not_to include(:kind, :because, :candidates)
        end

        it "claims nothing when a constructor was given a value by keyword and the nil came after" do
          found = origin do
            profile = fx[:Profile].new(plan: "paid")
            profile.instance_variable_set(:@plan, nil)
            page.plan(profile)
          end

          expect(found).to include(returned_by: "#{space}::Profile#plan")
          expect(found).not_to include(:kind, :because, :candidates)
        end

        it "names a method a parent class defines for the parent, whether it is called on an object or the class" do
          expect(origin { fx[:Desk].new.plain }).to include(returned_by: "#{space}::Lookup#plain")
          expect(origin { fx[:Desk].new.code }).to include(returned_by: "#{space}::Lookup.code")
        end

        it "names a class method a module gives the class by the module, whose method it is" do
          expect(origin { fx[:Desk].new.lookup }).to include(returned_by: "#{space}::Finders#lookup")
        end

        it "names a class method a module with no name gives the class by the class it was called on" do
          expect(origin { fx[:Desk].new.nameless_lookup }).to include(returned_by: "#{space}::Catalogue.search")
        end

        it "names a private class method a parent defines for the parent" do
          expect(origin { fx[:Desk].new.hidden }).to include(returned_by: "#{space}::Lookup.secret_code")
        end

        it "names a class method a parent with no name defines by what the recording calls that parent" do
          expect(origin { fx[:Desk].new.odd }).to include(returned_by: "#{space}::Lookup(anonymous).odd")
        end

        it "names a method a module with no name gives a class by the class" do
          expect(origin { fx[:Desk].new.unnamed }).to include(returned_by: "#{space}::Catalogue#unnamed")
        end

        it "names a method that was removed before the error was reported by the class it was called on" do
          expect(origin { fx[:Desk].new.vanishing }).to include(returned_by: "#{space}::Desk#gone")
        end

        it "tells an app's class from one of the recorder's own of the same name" do
          File.write(model_file("trail"), <<~RUBY)
            class Trail
              attr_reader :ends

              def initialize = @starts = 1
              def loud = ends.upcase
            end
          RUBY
          load model_file("trail")
          trail = ::Trail.new
          found = origin { trail.loud }

          expect(found).to include(kind: "process_memory", because: "this request has no call that built this Trail")
        ensure
          Object.send(:remove_const, :Trail)
        end

        it "names a class method of a class that has no name by what the recording calls the class" do
          expect(origin { fx[:Desk].new.muted }[:returned_by]).to end_with "(anonymous).display"
        end

        it "names a method of a class that has no name by what the recording calls the class" do
          nameless = fx[:Desk].blank.new
          found = origin { nameless.title }

          expect(found).to include(held_in: "@title")
          expect(found[:raised_in]).to end_with "(anonymous)#title"
          expect(found).not_to include(:kind)
        end

        it "follows a nil error that was rescued on its line and another raised in its place" do
          found = origin { fx[:Desk].new.relayed(fx[:Profile].new(nil)) }

          expect(found[:sentence]).to start_with "`upcase` was called on nil returned by #{space}::Profile#nickname"
          expect(found).to include(raised_in: "#{space}::Desk#relayed", kind: "set_in_request")
        end

        it "follows one in a request where nothing recorded was nil" do
          found = origin { fx[:Desk].new.delegated }

          expect(found).to include(raised_in: "#{space}::Desk#delegated", held_in: "@target")
        end

        def rescued(kind)
          yield
        rescue kind => e
          e
        end

        it "finds the calls that unwound from that line among later ones that passed it or unwound elsewhere" do
          desk = fx[:Desk].new
          found = Trace.request("GET /report") do
            failed = rescued(ArgumentError) { desk.relayed(fx[:Profile].new(nil)) }
            desk.relayed(fx[:Profile].new("sam"))
            rescued(NoMethodError) { desk.plain }
            Trace.nil_origin(failed, root: @dir)
          end

          expect(found).to include(raised_in: "#{space}::Desk#relayed", returned_by: "#{space}::Profile#nickname")
        end

        context "when a template raised" do
          def compile_as_a_template(klass, source, view, line)
            klass.class_eval(source, view, line)
          end

          def render(name, source)
            view = File.join(@dir, "app/views/#{name}")
            FileUtils.mkdir_p(File.dirname(view))
            File.write(view, source)
            compile_as_a_template(fx[:Page], "def _app_views_show__1 = @title.strip", view, 2)
            origin { page._app_views_show__1 }
          end

          it "names the template by its path and reads the tag that raised" do
            found = render("show.html.erb", "<h1>\n  <%= @title.strip %>\n</h1>\n")

            expect(found).to include(raised_in: "app/views/show.html.erb", raised_at: "app/views/show.html.erb:2",
                                     held_in: "@title")
            expect(found[:sentence])
              .to start_with "`strip` was called on nil held in @title, in app/views/show.html.erb"
          end

          it "names a template it cannot read by its path, and says no more of it" do
            found = render("show.html.haml", "%h1\n  = @title.strip\n")

            expect(found).to include(raised_in: "app/views/show.html.haml")
            expect(found).not_to include(:held_in, :kind)
          end
        end

        context "when a nil was handed on more times than are followed" do
          before { allow(NilOrigin).to receive(:hops).and_return(2) }

          it "stops at the last one it followed" do
            found = origin do
              profile = fx[:Profile].new
              profile.nickname = nil
              page.badge(profile)
            end

            expect(found[:set_through]).to eq ["#{space}::Badge had `text=` called with nil at app/models/page.rb:12",
                                               "#{space}::Card had `label=` called with nil at app/models/page.rb:10"]
            expect(found[:origin]).to eq(file: "app/models/page.rb", line: 10, reason: "`label=` called with nil")
          end
        end

        context "when older rows of the request were not read" do
          before { allow(NilOrigin).to receive(:most).and_return(60) }

          it "does not say the object was built before the request" do
            found = origin do
              profile = fx[:Profile].new(nil)
              10.times { profile.plan }
              page.title(profile)
            end

            expect(found[:rows_left_out]).to be_positive
            expect(found).not_to include(:kind)
          end
        end
      end

      RSpec.describe Provenance,
                     mutant_expression: %w[RuntimeAnalysis::Trace::NilOrigin* RuntimeAnalysis::Trace::Recorder*] do
        context "with the C wrapper", :extension do
          let(:mechanism) { :native }

          include_examples "finding where a nil was set in the request"
        end

        context "with a wrapper written in Ruby", :extension do
          let(:mechanism) { :ruby }

          include_examples "finding where a nil was set in the request"
        end
      end
    end
  end
end
