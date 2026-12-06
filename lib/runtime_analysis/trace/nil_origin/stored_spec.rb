# frozen_string_literal: true

require "support/held_models"
require "json"

module RuntimeAnalysis
  module Trace
    class StoredRow
      def self.columns(*names) = names.each { |name| define_method(name) { @row[name] } }

      def initialize(**row)
        @row = row
      end

      def read_attribute_before_type_cast(name) = @row[:"raw_#{name}"] || @row[name.to_sym]
      def read_attribute(name) = @row[name.to_sym]
      def self.pluck(*) = [nil]
      def self.memo = nil
    end

    StoredParcel = Struct.new(:label, :memo)

    class StoredView
      def initialize(record)
        @record = record
      end

      def invoice_prefix = @record.invoice_prefix
      def memo = @record.memo
      def status = @record.status
      def owner = @record.owner
    end

    class NilOrigin
      RSpec.shared_examples "finding a nil that came from a stored row" do
        include_context "with models recorded in a held request"

        let(:models) do
          {
            "records" => <<~RUBY, "billing" => <<~RUBY, "desk" => <<~RUBY
              class Account < RuntimeAnalysis::Trace::StoredRow
                columns :invoice_prefix, :name, :owner, :card, :status, :created_at, :updated_at, :cards, :keeper, :memo,
                        :display_name, :code, :kin

                def shout = invoice_prefix
                def new_record? = false

                def careful
                  name
                  invoice_prefix
                end

                def class_memo = Account.memo.upcase
                def twice_memo = memo.upcase + memo.upcase
                def kin_prefix = kin.invoice_prefix.upcase
                def path_memo = ::RuntimeAnalysis::Trace::StoredRow.memo.upcase

                def relabel
                  invoice_prefix = [].first
                  label = invoice_prefix
                  label.upcase
                end

                def tagged
                  invoice_prefix = [].first
                  Label.new(invoice_prefix).text
                end
              end

              class Owner < RuntimeAnalysis::Trace::StoredRow
                columns :phone, :boss, :created_at, :updated_at

                def ring = phone
                def account_memo = Account.pluck(:memo).first.upcase + "x".upcase
              end
            RUBY
              class Issuer
                def initialize(account)
                  @account = account
                end

                def number = @account.invoice_prefix.upcase
                def owner_name = @account.owner.upcase
                def card_name = @account.card.upcase
                def status_name = @account.status.upcase
                def loud = @account.shout.upcase
                def phone = owner.phone.upcase
                def owner = @account.owner
                def label = Label.new(@account.invoice_prefix).text
                def secret = setting.upcase
                def setting = ENV["NIL_FX_SECRET"]
                def unknown = @account.name.upcase

                def later
                  card = @account.card
                  card.upcase
                end

                def host = ENV["NIL_FX_HOST"].downcase
                def perform(code, locale = nil) = code.upcase + locale.to_s
                def greet(code, locale = nil) = locale.upcase + code
                def memo = recall.upcase
                def recall = [].first
              end

              class Label
                def initialize(prefix)
                  @prefix = prefix
                end

                def text = @prefix.upcase
              end
            RUBY
              class Sender
                def initialize(account)
                  @owner = account.owner
                end

                def phone = @owner.phone.upcase
              end

              class Clerk
                def initialize(account:)
                  @account = account
                end

                def number = @account.invoice_prefix.upcase

                def stamp
                  account = @account
                  account.invoice_prefix.upcase
                end

                def cards_name = @account.cards.upcase
                def near_phone = @account.keeper.boss.boss.boss.phone.upcase
                def far_phone = @account.keeper.boss.boss.boss.boss.phone.upcase
              end

              class Lazy
                def initialize
                  @account = nil
                end

                def take(account)
                  @account ||= account
                end

                def number = @account.invoice_prefix.upcase
              end

              class Holder
                def take(record)
                  @record ||= record
                end

                def number = @record.invoice_prefix.upcase
                def memo = @record.memo.upcase
                def phone = @record.owner.phone.upcase
                def status = @record.status.upcase
                def owner_name = @record.owner.upcase
                def keeper_name = @record.keeper.upcase
                def owner_label = Label.new(@record.owner).text
              end

              class Fallback
                def initialize(account, other = nil)
                  @account = account || other
                end

                def number = @account.invoice_prefix.upcase
              end

              class Adopter
                def initialize(account = nil)
                  @account = account
                end

                def adopt(account)
                  @account = account if account
                end

                def number = @account.invoice_prefix.upcase
              end

              class Desk
                def initialize(view)
                  @view = view
                end

                def number = @view.invoice_prefix.upcase
                def memo = @view.memo.upcase
                def phone = @view.owner.phone.upcase
              end

              class KeyLabel
                def initialize(prefix:)
                  @prefix = prefix
                end

                def text = @prefix.upcase
              end

              class Tagger
                def setting = ENV["NIL_FX_SECRET"]
                def tag = Label.new(setting).text
                def both = [Label.new(setting), Label.new(setting)].map(&:text)
                def keyed(options) = KeyLabel.new(**options).text
                def hosts = ENV["NIL_FX_HOST"].downcase + ENV["NIL_FX_PORT"].downcase
                def first_prefix = Account.pluck(:invoice_prefix).first.upcase
                def first_phone = Owner.pluck(:phone).first.upcase
                def of_nil = nil&.memo.upcase
                def tag_for(account) = Label.new(account&.invoice_prefix).text
                def weigh(parcel) = parcel.memo.upcase
                def guest_memo(account) = Guest.new(account).memo
              end

              class Jobs
                def remind(code, channel: nil) = channel.upcase + code

                def tidy(code)
                  short = code[5]
                  short.upcase
                end

                def trim(code)
                  code = code[5]
                  code.upcase
                end

                define_method(:relay) { |code| code.upcase }
                define_method(:stamp) { |account| account.invoice_prefix.upcase }

                def fade(code, tone = nil)
                  tone = code[5]
                  tone.upcase
                end

                def hush(code, tone: nil)
                  tone = code[5]
                  tone.upcase
                end

                def soften(code, tone = "soft")
                  tone = code[5]
                  tone.upcase
                end

                def countdown(left, code = "go") = left.zero? ? code.upcase : countdown(left - 1, nil)
                def headed(code) = @header.strip + code.to_s
              end

              class Issuer
                def account = @account
                def account_memo = @account.memo.upcase
                def careful = @account.careful.upcase
                def shown_as = @account.display_name.upcase
                def coded = @account.code.upcase
                def spaced = owner.phone.center(account.name.size)
                def owner_ring = owner.ring.upcase

                def replace(account)
                  @account = account
                end

                def maybe_owner(mode)
                  raise ArgumentError, "no owner" if mode == :fail
                  return @account if mode == :account

                  @account.owner if mode == :yes
                end

                def relabelled(after)
                  maybe_owner(:account)
                  label = Label.new(maybe_owner(:yes).phone)
                  begin
                    maybe_owner(after)
                  rescue ArgumentError
                    nil
                  end
                  label.text
                end
              end

              class Keeper
                def take(owner)
                  @owner ||= owner
                end

                def phone = @owner.phone.upcase

                def take_key(owner)
                  @key_owner ||= owner
                end

                def key_phone = @key_owner.phone.upcase

                def local_phone(account)
                  owner = account && account.owner
                  owner.phone.upcase
                end
              end

              class Courier
                def initialize(account)
                  @contact = account.owner
                end

                def phone = @contact.phone.upcase
              end

              class Deep
                def number(account, left) = left.zero? ? Issuer.new(account).number : Deep.new.number(account, left - 1)
              end

              class Wallet
                attr_writer :account

                def number = @account.invoice_prefix.upcase
              end

              class Pairing
                def initialize(owner, account)
                  @owner = owner
                  @account = account
                end

                def number = @account.invoice_prefix.upcase
              end

              class Caller
                def initialize(depot)
                  @depot = depot
                end

                def phone = @depot.phone.upcase
              end

              class Clerk
                def chained(record)
                  one = record
                  two = one
                  three = two
                  four = three
                  four.invoice_prefix.upcase
                end

                def overlong(record)
                  one = record
                  two = one
                  three = two
                  four = three
                  five = four
                  five.invoice_prefix.upcase
                end

                def muddled(record)
                  account = record
                  account = account
                  account.invoice_prefix.upcase
                end
              end

              class Desk
                def status = @view.status.upcase
                def owner_name = @view.owner.upcase
              end

              class Bundle
                def initialize(a, account, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q)
                  @account = account
                end

                def number = @account.invoice_prefix.upcase
              end

              class Teller
                def initialize(branch:, account:)
                  @account = account
                end

                def number = @account.invoice_prefix.upcase
              end

              class Crowd
                def initialize(account:, **rest)
                  @account = account
                end

                def number = @account.invoice_prefix.upcase
              end

              class Guest
                def initialize(account)
                  @account = account
                end

                def memo = @account&.memo.upcase
              end

              class Peek
                def memo = @account&.memo.upcase
              end

              class Opt
                def initialize(account: nil)
                  @account = account
                end

                def number = @account.invoice_prefix.upcase
              end

              class Paired
                def initialize(account, owner)
                  @record = account
                  @owner = owner
                end

                def number = @record.invoice_prefix.upcase
              end

              class Named
                def initialize(record:)
                  @record = record
                end

                def number = @record.invoice_prefix.upcase
              end

              class Maybe
                def take(record)
                  @record = record if record
                end

                def number = @record.invoice_prefix.upcase
              end

              class Stale
                def shout
                  stale = [].first
                  stale.upcase
                end
              end

              class Sheet
                def prefix_for(note: nil, account: nil) = account.invoice_prefix.upcase
              end
            RUBY
          }
        end

        let(:index_file) { File.join(@dir, "nil_index.json") }
        let(:long_ago) { Time.utc(2025, 3, 10) }
        let(:row) { { name: "Brindle", created_at: long_ago, updated_at: long_ago } }
        let(:account) { fx[:Account].new(**row) }

        def columns(*names) = names.to_h { |name| [name, { "null" => true, "default" => false }] }

        def collected = allow(ObjectSpace).to receive(:_id2ref).and_raise(RangeError)

        def taken_by_the_collector(object)
          lost = object.__id__
          allow(ObjectSpace).to receive(:_id2ref).and_wrap_original do |find, id|
            id == lost ? raise(RangeError) : find.call(id)
          end
          object
        end

        def said_with_no_row(column, model)
          "#{column} read nil on this #{space}::#{model}; no row was read, so it is NULL if the record was saved"
        end

        def desk_line(text) = models["desk"].lines.index { |line| line.include?(text) } + 2

        let(:migration) { "db/migrate/20260914101500_add_prefix.rb" }
        let(:prefix) do
          { "null" => true, "default" => false, "added_at" => "20260914101500", "backfilled" => false,
            "added_by" => { "file" => migration, "line" => 3 } }
        end
        let(:account_model) do
          { "table" => "accounts", "audit" => "paper_trail", "enums" => ["status"],
            "columns" => columns("owner_id", "status").merge("name" => { "null" => false },
                                                             "code" => { "default" => false },
                                                             "memo" => { "null" => true, "default" => true },
                                                             "invoice_prefix" => prefix),
            "assocs" => { "owner" => { "kind" => "belongs_to", "model" => "#{space}::Owner", "key" => "owner_id" },
                          "card" => { "kind" => "has_one", "model" => "#{space}::Card", "key" => "account_id" },
                          "cards" => { "kind" => "has_many", "model" => "#{space}::Card", "key" => "account_id" },
                          "keeper" => { "kind" => "belongs_to", "model" => "#{space}::Owner", "key" => "keeper_id" } } }
        end
        let(:prefix_writers) do
          [{ "site" => 1, "file" => "lib/tasks/clean.rake", "line" => 4, "how" => "update_all", "nil" => true,
             "ran" => 3 },
           { "site" => 2, "file" => migration, "line" => 3, "how" => "migration", "nil" => true },
           { "site" => 3, "file" => "db/seeds.rb", "line" => 2, "how" => "seed", "ran" => 0 },
           { "site" => 4, "file" => "app/controllers/accounts_controller.rb", "line" => 9, "how" => "update" }]
        end
        let(:setting) do
          { "file" => "app/models/billing.rb", "line" => 16, "kind" => "never_configured", "sub_kind" => "environment",
            "says" => "ENV[\"NIL_FX_SECRET\"] is not set" }
        end
        let(:host_site) do
          { "called" => "downcase", "file" => "app/models/billing.rb", "line" => 20, "kind" => "never_configured",
            "says" => "ENV[\"NIL_FX_HOST\"] is not set", "at" => 24 }
        end
        let(:recall) do
          [{ "file" => "app/models/billing.rb", "line" => 28, "kind" => "nothing_matched", "says" => "nothing" },
           { "file" => "app/models/billing.rb", "line" => 28, "kind" => "process_memory", "says" => "held in @memo" },
           { "file" => "app/models/billing.rb", "line" => 28, "kind" => "absent_key", "says" => "no such key" }]
        end
        let(:hosts_sites) { [hosts_site] }
        let(:owner_writers) do
          [{ "file" => "app/models/account.rb", "line" => 12, "how" => "callback", "nil" => true },
           { "file" => "app/controllers/accounts_controller.rb", "line" => 14, "how" => "update" }]
        end
        let(:memo_sites) do
          ["def weigh", "def memo = @account&.memo"].to_h do |text|
            ["app/models/desk.rb:#{desk_line(text)}", [memo_site("app/models/desk.rb", desk_line(text))]]
          end
        end
        let(:own_line) { models["records"].lines.index { |line| line.include?("def twice_memo") } + 2 }
        let(:kin_line) { own_line + 1 }
        let(:class_line) { own_line - 1 }
        let(:owner_line) { models["records"].lines.index { |line| line.include?("def account_memo") } + 2 }

        def memo_site(file, line)
          { "called" => "upcase", "file" => file, "line" => line, "kind" => "stored_null",
            "model" => "#{space}::Account", "attr" => "memo", "says" => "accounts.memo is NULL in the row read" }
        end
        let(:phone_site) do
          { "called" => "upcase", "file" => "app/models/desk.rb", "line" => desk_line("def first_phone"),
            "kind" => "stored_null", "model" => "#{space}::Owner", "attr" => "phone",
            "says" => "owners.phone is NULL in the row read" }
        end
        let(:hosts_site) do
          { "called" => "downcase", "file" => "app/models/desk.rb", "line" => desk_line("def hosts"),
            "kind" => "never_configured", "says" => "ENV[\"NIL_FX_HOST\"] is not set" }
        end
        let(:plucked_site) do
          { "called" => "upcase", "file" => "app/models/desk.rb", "line" => desk_line("def first_prefix"),
            "kind" => "stored_null", "model" => "#{space}::Account", "attr" => "invoice_prefix",
            "says" => "accounts.invoice_prefix is NULL in the row read" }
        end
        let(:owner_model) do
          { "table" => "owners", "columns" => { "phone" => { "null" => true } },
            "assocs" => { "boss" => { "kind" => "belongs_to", "model" => "#{space}::Owner", "key" => "boss_id" } } }
        end
        let(:index_contents) do
          { "version" => 1, "commit" => "abc1234", "files" => {},
            "sites" => { "app/models/billing.rb:24" => [host_site],
                         "app/models/desk.rb:#{desk_line("def hosts")}" => hosts_sites,
                         "app/models/desk.rb:#{desk_line("def first_phone")}" => [phone_site], **memo_sites,
                         "app/models/records.rb:#{own_line}" => [memo_site("app/models/records.rb", own_line)],
                         "app/models/records.rb:#{owner_line}" => [memo_site("app/models/records.rb", owner_line)],
                         "app/models/records.rb:#{class_line}" => [memo_site("app/models/records.rb", class_line)],
                         "app/models/records.rb:#{kin_line}" =>
                           [memo_site("app/models/records.rb", kin_line).merge("attr" => "invoice_prefix")],
                         "app/models/desk.rb:#{desk_line("def first_prefix")}" => [plucked_site] },
            "returns" => { "#{space}::Issuer#setting" => [setting], "#{space}::Issuer#recall" => recall,
                           "#{space}::Tagger#setting" => [setting] },
            "models" => { "#{space}::Account" => account_model, "#{space}::Owner" => owner_model,
                          "#{space}::Depot" => { "table" => "depots", "columns" => columns("phone", "invoice_prefix") },
                          "#{space}::KeyOwner" => { "table" => "key_owners", "columns" => columns("phone") } },
            "writes" => { "#{space}::Account" => { "invoice_prefix" => prefix_writers, "owner_id" => owner_writers } } }
        end

        before do
          File.write(index_file, JSON.generate(index_contents))
          NilOrigin.index = Index.load(index_file, root: @dir, revision: "abc1234")
        end

        after { NilOrigin.index = nil }

        it "says a column was NULL in the row, and lists who could have written it" do
          found = origin { fx[:Issuer].new(account).number }

          expect(found).to include(
            kind: "stored_null", because: "accounts.invoice_prefix is NULL in this #{space}::Account",
            index: "abc1234", schema: { nullable: true, default: false, backfilled: false,
                                        added_by: { file: migration, line: 3 } },
            row: %w[created_before_column_added never_updated], audit: "paper_trail"
          )
          expect(found[:writers]).to eq [
            { file: migration, line: 3, how: "migration",
              why: "added the column with no default and no backfill, after this row was created" },
            { file: "lib/tasks/clean.rake", line: 4, how: "update_all",
              why: "writes nil, with no validation or callback" },
            { file: "db/seeds.rb", line: 2, how: "seed", why: "the seeds create the row; never ran in a recording" },
            { file: "app/controllers/accounts_controller.rb", line: 9, how: "update",
              why: "assigns a value that can be nil; the row was never updated" }
          ]
        end

        it "leaves the migration where the index ranked it for a row created after the column" do
          row[:created_at] = Time.utc(2026, 10, 1)
          row[:updated_at] = Time.utc(2026, 10, 2)
          found = origin { fx[:Issuer].new(account).number }

          expect(found[:row]).to eq ["updated_after_created"]
          expect(found[:writers].map { |site| site[:how] }).to eq %w[update_all migration update seed]
        end

        it "follows a model's own method that hands the column back" do
          found = origin { fx[:Issuer].new(account).loud }

          expect(found).to include(kind: "stored_null", returned_by: "#{space}::Account#shout",
                                   row: %w[created_before_column_added never_updated])
          expect(found[:writers].size).to eq 4
        end

        it "reads what a model's method hands back from the last thing it does" do
          expect(origin { fx[:Issuer].new(account).careful })
            .to include(kind: "stored_null", because: "accounts.invoice_prefix is NULL in this #{space}::Account")
        end

        it "tells a key that is NULL from a key whose row is gone" do
          expect(origin { fx[:Issuer].new(account).owner_name })
            .to include(kind: "stored_null", because: "accounts.owner_id is NULL in this #{space}::Account",
                        schema: { nullable: true, default: false })

          row[:raw_owner_id] = 7
          keyed = fx[:Account].new(**row)
          expect(origin { fx[:Issuer].new(keyed).owner_name })
            .to include(kind: "nothing_matched",
                        because: "accounts.owner_id is set and no row of #{space}::Owner has that id")
        end

        it "says nothing matched for an association kept on the other table" do
          found = origin { fx[:Issuer].new(account).card_name }

          expect(found).to include(kind: "nothing_matched",
                                   because: "no row of #{space}::Card belongs to this #{space}::Account")
          expect(found).not_to include(:writers)
        end

        it "follows a local variable on the raising line back to what the method assigned it" do
          expect(origin { fx[:Issuer].new(account).later }).to include(kind: "nothing_matched")
        end

        it "says a stored value maps to nothing for an enum that is set" do
          unset = "accounts.status is NULL in this #{space}::Account"
          expect(origin { fx[:Issuer].new(account).status_name }).to include(kind: "stored_null", because: unset)
          collected
          expect(origin { fx[:Holder].new.tap { |held| held.take(account) }.status }).not_to include(:kind, :because)
          allow(ObjectSpace).to receive(:_id2ref).and_call_original

          row[:raw_status] = 7
          set = fx[:Account].new(**row)
          found = origin { fx[:Issuer].new(set).status_name }

          expect(found).to include(kind: "nothing_matched",
                                   because: "accounts.status holds a value the enum does not name")
        end

        it "reaches a record through a call the request recorded, and reads its row" do
          row[:owner] = fx[:Owner].new(created_at: long_ago, updated_at: long_ago)
          found = origin { fx[:Issuer].new(account).phone }

          expect(found).to include(kind: "stored_null", because: "owners.phone is NULL in this #{space}::Owner",
                                   row: ["never_updated"], schema: { nullable: true, default: false })
        end

        it "says nothing of a row that has not both of its timestamps" do
          [{}, { created_at: long_ago }, { updated_at: long_ago }].each do |stamps|
            row[:owner] = fx[:Owner].new(**stamps)
            found = origin { fx[:Issuer].new(fx[:Account].new(**row)).phone }

            expect(found).to include(kind: "stored_null")
            expect(found).not_to include(:row)
          end
        end

        it "compares the row's creation with the migration in UTC" do
          row[:created_at] = row[:updated_at] = Time.new(2026, 9, 14, 11, 0, 0, "+02:00")

          expect(origin { fx[:Issuer].new(account).number }[:row]).to eq %w[created_before_column_added never_updated]
        end

        context "when the migration that added the column is not named by a time to the second" do
          let(:prefix) { super().merge("added_at" => "20260914") }

          it "does not say the row was created before it" do
            expect(origin { fx[:Issuer].new(account).number }[:row]).to eq ["never_updated"]
          end
        end

        it "says a column that is no enum was NULL though the row has something stored under its name" do
          row[:raw_memo] = "kept"
          found = origin { fx[:Issuer].new(account).account_memo }

          expect(found).to include(kind: "stored_null", because: "accounts.memo is NULL in this #{space}::Account",
                                   schema: { nullable: true, default: true })
        end

        it "reaches a record through a model's own method, and through a call made before another on the line" do
          row[:owner] = fx[:Owner].new(created_at: long_ago, updated_at: long_ago)
          told = { kind: "stored_null", because: "owners.phone is NULL in this #{space}::Owner",
                   row: ["never_updated"] }

          expect(origin { fx[:Issuer].new(account).owner_ring }).to include(told)
          expect(origin { fx[:Issuer].new(account).spaced }).to include(told)
        end

        it "reaches a record through the last call of that name that returned one" do
          row[:owner] = fx[:Owner].new(created_at: long_ago, updated_at: long_ago)

          %i[none fail].each do |after|
            expect(origin { fx[:Issuer].new(account).relabelled(after) })
              .to include(kind: "stored_null", because: "owners.phone is NULL in this #{space}::Owner",
                          row: ["never_updated"])
          end
        end

        it "finds the row of a record a writer was given, or the last of two calls that set the variable" do
          whole = { kind: "stored_null", row: %w[created_before_column_added never_updated] }
          written = -> { fx[:Wallet].new.tap { |wallet| wallet.account = account } }
          replaced = -> { fx[:Issuer].new(fx[:Owner].new).tap { |issuer| issuer.replace(account) } }

          expect(origin { written.call.number }).to include(whole)
          expect(origin { replaced.call.number }).to include(whole)
          expect(origin { fx[:Pairing].new(fx[:Owner].new, account).number }).to include(whole)
        end

        it "finds that row from what the calls were given when the object that raised is gone" do
          whole = { kind: "stored_null", row: %w[created_before_column_added never_updated] }
          written = -> { fx[:Wallet].new.tap { |wallet| wallet.account = account } }
          memoised = -> { fx[:Maybe].new.tap { |maybe| maybe.take(account) } }

          expect(origin { taken_by_the_collector(written.call).number }).to include(whole)
          expect(origin { taken_by_the_collector(fx[:Paired].new(account, fx[:Owner].new)).number }).to include(whole)
          expect(origin { taken_by_the_collector(fx[:Named].new(record: account)).number }).to include(whole)
          expect(origin { taken_by_the_collector(memoised.call).number }).not_to include(:row)
        end

        it "takes the index's word for a line it names a model for, whatever the line now reads" do
          index_contents["sites"]["app/models/desk.rb:#{desk_line("stale.upcase")}"] =
            [memo_site("app/models/desk.rb", desk_line("stale.upcase"))]
          File.write(index_file, JSON.generate(index_contents))
          NilOrigin.index = Index.load(index_file, root: @dir, revision: "abc1234")

          expect(origin { fx[:Stale].new.shout })
            .to include(kind: "stored_null", because: said_with_no_row("accounts.memo", "Account"))
        end

        it "leaves out a call that set the variable after the attribute was read" do
          found = Trace.request("GET /report") do
            issuer = fx[:Issuer].new(account)
            begin
              issuer.number
            rescue NoMethodError => e
              issuer.replace(fx[:Owner].new)
              Trace.nil_origin(e, root: @dir)
            end
          end

          expect(found).to include(kind: "stored_null", row: %w[created_before_column_added never_updated])
        end

        it "follows a local variable through four others to the record, and no further" do
          expect(origin { fx[:Clerk].new(account: account).chained(account) })
            .to include(kind: "stored_null", row: %w[created_before_column_added never_updated])
          expect(origin { fx[:Clerk].new(account: account).overlong(account) }).not_to include(:row)
        end

        it "takes the model a local variable is named for when it is assigned from itself" do
          found = origin { fx[:Clerk].new(account: account).muddled(account) }

          expect(found).to include(kind: "stored_null",
                                   because: said_with_no_row("accounts.invoice_prefix", "Account"))
          expect(found).not_to include(:row)
        end

        it "takes the model a variable of two words, or a local variable, is named for" do
          collected
          row[:owner] = fx[:Owner].new
          keeper = fx[:Keeper].new
          keeper.take(fx[:Owner].new)
          keeper.take_key(fx[:Owner].new)
          owners = said_with_no_row("owners.phone", "Owner")

          expect(origin { keeper.phone }).to include(because: owners)
          expect(origin { keeper.local_phone(account) }).to include(because: owners)
          expect(origin { keeper.key_phone }).to include(because: said_with_no_row("key_owners.phone", "KeyOwner"))
        end

        it "reads no row of an object of a model's name that is no record" do
          fx.const_set(:Depot, Class.new { attr_reader :phone })
          found = origin { fx[:Caller].new(fx[:Depot].new).phone }

          expect(found).to include(kind: "stored_null", because: said_with_no_row("depots.phone", "Depot"))
          expect(found).not_to include(:row)
        end

        it "claims nothing of an attribute read from a nil written in the source" do
          expect(origin { fx[:Tagger].new.of_nil }).not_to include(:kind)
        end

        it "names the stored column behind a nil the request then handed to a constructor" do
          found = origin { fx[:Issuer].new(account).label }

          expect(found).to include(
            kind: "stored_null", held_in: "@prefix", index: "abc1234",
            origin: { file: "app/models/billing.rb", line: 14, reason: "built with nil for `prefix`" },
            row: %w[created_before_column_added never_updated]
          )
          expect(found[:because]).to eq "accounts.invoice_prefix is NULL in this #{space}::Account"
          expect(found[:writers].size).to eq 4
        end

        it "says what the index says of a method that returned the nil" do
          found = origin { fx[:Issuer].new(account).secret }

          expect(found).to include(
            kind: "never_configured", sub_kind: "environment", because: "ENV[\"NIL_FX_SECRET\"] is not set",
            index: "abc1234",
            origin: { file: "app/models/billing.rb", line: 16, reason: "ENV[\"NIL_FX_SECRET\"] is not set" }
          )
        end

        context "when the index gives a method two ways to return nil" do
          let(:same) do
            { "file" => "app/models/billing.rb", "line" => 28, "kind" => "absent_key", "says" => "no such key" }
          end

          context "when they are of one kind" do
            let(:recall) { [same, same.merge("says" => "nor this one")] }

            it "says the first" do
              expect(origin { fx[:Issuer].new(account).memo }).to include(kind: "absent_key", because: "no such key")
            end
          end

          context "when they are of two kinds, or of two kinds within one" do
            let(:recall) { [same, same.merge("kind" => "nothing_matched")] }

            it "claims neither" do
              expect(origin { fx[:Issuer].new(account).memo }).not_to include(:kind)
            end

            context "when only the kind within differs" do
              let(:recall) { [same.merge("sub_kind" => "hash"), same.merge("sub_kind" => "array")] }

              it "claims neither" do
                expect(origin { fx[:Issuer].new(account).memo }).not_to include(:kind)
              end
            end
          end
        end

        context "when the index gives a raising line two ways to meet nil, of one kind" do
          let(:hosts_sites) { [hosts_site, hosts_site.merge("says" => "nor is this")] }

          it "says the first" do
            expect(origin { fx[:Tagger].new.hosts })
              .to include(kind: "never_configured", because: "ENV[\"NIL_FX_HOST\"] is not set")
          end
        end

        context "when the index gives a raising line two ways to meet nil, of two kinds" do
          let(:hosts_sites) { [hosts_site, hosts_site.merge("kind" => "absent_key")] }

          it "claims neither" do
            expect(origin { fx[:Tagger].new.hosts }).not_to include(:kind)
          end
        end

        context "when the index file lacks what its writer puts in every entry" do
          let(:prefix_writers) { super().tap { |sites| sites.first.delete("how") } }
          let(:setting) { super().except("says") }
          let(:owner_model) { super().except("table") }
          let(:plucked_site) { super().except("attr") }

          it "says what it still can of a stored NULL, and nothing of what the broken entries were for" do
            row[:owner] = fx[:Owner].new
            whole = origin { fx[:Issuer].new(account).number }

            expect(whole).to include(kind: "stored_null", index: "abc1234")
            expect(whole[:writers].map { |site| site[:how] }).to eq %w[migration seed update]
            expect(origin { fx[:Issuer].new(account).secret })
              .to include(returned_by: "#{space}::Issuer#setting", index: "abc1234")
            [-> { fx[:Issuer].new(account).secret }, -> { fx[:Issuer].new(account).phone },
             -> { fx[:Tagger].new.first_prefix }].each do |failing|
              expect(origin(&failing)).not_to include(:kind)
            end
          end

          context "when an association lacks the key it is kept under" do
            let(:account_model) { super().tap { |model| model["assocs"]["owner"].delete("key") } }

            it "claims nothing of that association" do
              expect(origin { fx[:Issuer].new(account).owner_name }).not_to include(:kind)
            end
          end
        end

        it "claims nothing of a local variable that is named as a column is" do
          expect(origin { account.relabel }).not_to include(:kind)
        end

        it "does not take a local variable handed to a constructor for an attribute of that name" do
          found = origin { account.tagged }

          expect(found).to include(kind: "set_in_request")
          expect(found).not_to include(:writers, :upstream)
        end

        it "says only that the request set the nil when the call that handed it on has no recorded caller" do
          found = origin { fx[:Label].new(account.invoice_prefix).text }

          expect(found).to include(kind: "set_in_request")
          expect(found).not_to include(:upstream, :writers)
        end

        it "says a column read for many rows was NULL in the model the index names, of two that have it" do
          expect(origin { fx[:Tagger].new.first_phone })
            .to include(kind: "stored_null", because: said_with_no_row("owners.phone", "Owner"))
        end

        it "does not say a job was given nil when the raising line read an instance variable" do
          found = origin("#{space}::Jobs#headed") { fx[:Jobs].new.headed(nil) }

          expect(found).to include(held_in: "@header")
          expect(found).not_to include(:kind, :passed_through)
        end

        it "does not take a call a job made of itself for the job being run" do
          expect(origin("#{space}::Jobs#countdown") { fx[:Jobs].new.countdown(1) }).not_to include(:kind)
        end

        it "says what the index says of the raising line when no method returned the nil" do
          found = origin { fx[:Issuer].new(account).host }

          expect(found).to include(
            kind: "never_configured", because: "ENV[\"NIL_FX_HOST\"] is not set",
            origin: { file: "app/models/billing.rb", line: 24, reason: "ENV[\"NIL_FX_HOST\"] is not set" }
          )
        end

        it "takes process memory for a method that can also give nil another way" do
          expect(origin { fx[:Issuer].new(account).memo }).to include(kind: "process_memory", because: "held in @memo")
        end

        it "says a job was enqueued with nil for an argument" do
          found = origin("#{space}::Issuer#perform") { fx[:Issuer].new(account).perform(nil) }

          expect(found).to include(
            kind: "outside_taxonomy", sub_kind: "crossed_boundary",
            because: "the job was given nil for `code`: it was nil when the job was enqueued, " \
                     "in another request or process"
          )
          expect(origin("#{space}::Issuer#greet") { fx[:Issuer].new(account).greet("x", nil) }[:because])
            .to start_with "the job was given nil for `locale`"
        end

        it "says a job was enqueued without an argument that defaults to nil" do
          found = origin("#{space}::Issuer#perform") { fx[:Issuer].new(account).greet("x") }
          expect(found).not_to include(:kind)

          found = origin("#{space}::Issuer#greet") { fx[:Issuer].new(account).greet("x") }
          expect(found).to include(
            kind: "outside_taxonomy", sub_kind: "crossed_boundary",
            because: "the job was run without `locale`, which defaults to nil: " \
                     "it was enqueued before the parameter was there",
            origin: { file: "app/models/billing.rb", line: 26, reason: "`locale` defaults to nil" }
          )
        end

        it "says a job was run without a keyword that defaults to nil" do
          found = origin("#{space}::Jobs#remind") { fx[:Jobs].new.remind("x") }

          expect(found).to include(
            kind: "outside_taxonomy", sub_kind: "crossed_boundary",
            because: "the job was run without `channel`, which defaults to nil: " \
                     "it was enqueued before the parameter was there"
          )
        end

        it "claims nothing of a nil a job worked out for itself" do
          expect(origin("#{space}::Jobs#tidy") { fx[:Jobs].new.tidy("short") }).not_to include(:kind)
          expect(origin("#{space}::Jobs#trim") { fx[:Jobs].new.trim("short") }).not_to include(:kind)
        end

        it "claims nothing of a nil a job gave a parameter it was run with, or one that defaults to a value" do
          expect(origin("#{space}::Jobs#fade") { fx[:Jobs].new.fade("short", "loud") }).not_to include(:kind)
          expect(origin("#{space}::Jobs#hush") { fx[:Jobs].new.hush("short", tone: "loud") }).not_to include(:kind)
          expect(origin("#{space}::Jobs#soften") { fx[:Jobs].new.soften("short") }).not_to include(:kind)
        end

        it "says a job was run without an argument when no index was loaded" do
          NilOrigin.index = nil
          found = origin("#{space}::Issuer#greet") { fx[:Issuer].new(account).greet("x") }

          expect(found).to include(index: "none: no index was loaded")
          expect(found[:origin]).to include(file: "app/models/billing.rb", line: 26)
        end

        it "claims nothing of a job whose method has no parameters to read in its source" do
          expect(origin("#{space}::Jobs#relay") { fx[:Jobs].new.relay(nil) }).not_to include(:kind)
        end

        it "says a record that was never saved was never given the attribute" do
          account.define_singleton_method(:new_record?) { true }
          found = origin { fx[:Issuer].new(account).number }

          expect(found).to include(
            kind: "never_assigned",
            because: "this #{space}::Account was built in this request and is not saved, " \
                     "and was given no invoice_prefix"
          )
          expect(found).not_to include(:writers)
        end

        it "finds the row of a record a constructor was given by keyword, and through a local variable" do
          expect(origin { fx[:Clerk].new(account: account).number })
            .to include(kind: "stored_null", row: %w[created_before_column_added never_updated])
          expect(origin { fx[:Clerk].new(account: account).stamp })
            .to include(kind: "stored_null", row: %w[created_before_column_added never_updated])
        end

        it "finds the row of a record that was one of many arguments, or one of many keywords" do
          others = (1..16).to_h { |number| [:"key#{number}", number] }
          built = [-> { fx[:Bundle].new(1, account, *Array.new(15, 1)) },
                   -> { fx[:Teller].new(branch: "north", account: account) },
                   -> { fx[:Crowd].new(account: account, **others) }]

          built.each do |build|
            expect(origin { build.call.number })
              .to include(kind: "stored_null", row: %w[created_before_column_added never_updated])
          end
        end

        it "takes the model a variable is named for when its constructor was not given the keyword it is set from" do
          collected
          found = origin do
            opt = fx[:Opt].new
            opt.instance_variable_set(:@account, account)
            opt.number
          end

          expect(found).to include(kind: "stored_null",
                                   because: said_with_no_row("accounts.invoice_prefix", "Account"))
          expect(found).not_to include(:row)
        end

        it "follows an association a constructor read to the model it leads to" do
          row[:owner] = fx[:Owner].new
          expect(origin { fx[:Courier].new(account).phone })
            .to include(kind: "stored_null", because: said_with_no_row("owners.phone", "Owner"))
          found = origin { fx[:Sender].new(account).phone }

          expect(found).to include(kind: "stored_null", because: said_with_no_row("owners.phone", "Owner"))
          expect(found).not_to include(:row)
        end

        it "follows associations four steps back from the attribute, and no further" do
          chain = Array.new(4).inject(fx[:Owner].new) { |boss, _| fx[:Owner].new(boss: boss) }
          row[:keeper] = chain

          expect(origin { fx[:Clerk].new(account: account).near_phone })
            .to include(kind: "stored_null", because: said_with_no_row("owners.phone", "Owner"))
          expect(origin { fx[:Clerk].new(account: account).far_phone }).not_to include(:kind)
        end

        it "takes the model a variable is named for when the rows do not say what it held" do
          memoised = -> { fx[:Lazy].new.tap { |lazy| lazy.take(account) } }
          either = -> { fx[:Fallback].new(account) }
          adopted = -> { fx[:Adopter].new.tap { |adopter| adopter.adopt(account) } }
          given_nil = -> { fx[:Adopter].new(nil).tap { |adopter| adopter.adopt(account) } }
          collected

          [memoised, either, adopted, given_nil].each do |built|
            found = origin { built.call.number }

            expect(found).to include(kind: "stored_null",
                                     because: said_with_no_row("accounts.invoice_prefix", "Account"))
            expect(found).not_to include(:row)
          end
        end

        it "takes the one model that has the attribute when nothing says what it was read from" do
          collected
          expect(origin { fx[:Holder].new.tap { |held| held.take(account) }.memo })
            .to include(kind: "stored_null", because: said_with_no_row("accounts.memo", "Account"))
        end

        it "claims nothing of an attribute two models have when nothing says which it was read from" do
          collected
          expect(origin { fx[:Holder].new.tap { |held| held.take(account) }.number }).not_to include(:kind)
        end

        it "takes the model an association is named for when what it was read from is not known" do
          collected
          row[:owner] = fx[:Owner].new
          holder = fx[:Holder].new.tap { |held| held.take(account) }

          expect(origin { holder.phone }).to include(because: said_with_no_row("owners.phone", "Owner"))
          expect(origin { fx[:Desk].new(StoredView.new(account)).phone })
            .to include(because: said_with_no_row("owners.phone", "Owner"))
        end

        it "claims no stored NULL for what was read from an object the rows show is no model" do
          expect(origin { fx[:Desk].new(StoredView.new(account)).memo }).not_to include(:kind)
          expect(origin { fx[:Tagger].new.weigh(StoredParcel.new("box", nil)) }).not_to include(:kind)
          expect(origin { account.path_memo }).not_to include(:kind)
        end

        it "claims no stored NULL by what the index says of the raising line when the rows show no record was read" do
          expect(origin { fx[:Tagger].new.weigh(StoredParcel.new("box", nil)) }).not_to include(:kind)
          expect(origin { fx[:Tagger].new.guest_memo(nil) }).not_to include(:kind)
          expect(origin { fx[:Tagger].new.guest_memo(account) }).to include(kind: "stored_null", row: ["never_updated"])
        end

        it "reads the row of the record a method ran on, when the index says its line read that model" do
          expect(origin { account.twice_memo })
            .to include(kind: "stored_null", because: "accounts.memo is NULL in this #{space}::Account",
                        row: ["never_updated"])
          expect(origin { fx[:Tagger].new.first_prefix }).not_to include(:row)
        end

        it "takes the index's word for a line whose receiver the rows show nothing of, and reads no row" do
          expect(origin { account.class_memo })
            .to include(kind: "stored_null", because: said_with_no_row("accounts.memo", "Account"))
        end

        it "reads no row for a line that read another record, or a record of another model" do
          row[:kin] = fx[:Account].new(created_at: long_ago, updated_at: long_ago + 60)
          owner = fx[:Owner].new(created_at: long_ago, updated_at: long_ago)

          expect(origin { account.kin_prefix })
            .to include(kind: "stored_null", because: said_with_no_row("accounts.invoice_prefix", "Account"))
          expect(origin { owner.account_memo })
            .to include(kind: "stored_null", because: said_with_no_row("accounts.memo", "Account"))
        end

        it "takes the model a variable is named for when the object that held it is gone, though `&.` read it" do
          collected
          found = origin do
            peek = fx[:Peek].new
            peek.instance_variable_set(:@account, account)
            peek.memo
          end

          expect(found).to include(kind: "stored_null", because: said_with_no_row("accounts.memo", "Account"))
        end

        it "reads the record a variable of the object that raised holds, when no call of the request set it" do
          found = origin do
            opt = fx[:Opt].new
            opt.instance_variable_set(:@account, account)
            opt.number
          end

          expect(found).to include(kind: "stored_null", row: %w[created_before_column_added never_updated])
        end

        it "claims no stored NULL for what `&.` read from a nil the rows show" do
          found = origin { fx[:Tagger].new.tag_for(nil) }

          expect(found).to include(kind: "set_in_request")
          expect(found).not_to include(:writers, :upstream)
        end

        it "reads no row for an attribute a parameter of a block was called for" do
          found = origin { fx[:Jobs].new.stamp(account) }

          expect(found).to include(kind: "stored_null")
          expect(found).not_to include(:row)
        end

        it "reads the row of a record only the failing call held, though the collector has run since" do
          found = Trace.request("GET /report") do
            fx[:Issuer].new(fx[:Account].new(**row)).number
          rescue NoMethodError => e
            GC.start
            Trace.nil_origin(e, root: @dir)
          end

          expect(found).to include(kind: "stored_null", row: %w[created_before_column_added never_updated],
                                   because: "accounts.invoice_prefix is NULL in this #{space}::Account")
        end

        it "reads that row when the error unwound through more calls than it keeps the objects of" do
          found = Trace.request("GET /report") do
            fx[:Deep].new.number(fx[:Account].new(**row), 40)
          rescue NoMethodError => e
            GC.start
            Trace.nil_origin(e, root: @dir)
          end

          expect(found).to include(kind: "stored_null", row: %w[created_before_column_added never_updated])
        end

        it "reads the row of a record passed by keyword and read from where the error was raised, though collected" do
          found = Trace.request("GET /report") do
            fx[:Sheet].new.prefix_for(note: "urgent", account: fx[:Account].new(**row))
          rescue NoMethodError => e
            3.times { GC.start(full_mark: true, immediate_sweep: true) }
            GC.compact
            Trace.nil_origin(e, root: @dir)
          end

          expect(found).to include(kind: "stored_null",
                                   because: "accounts.invoice_prefix is NULL in this #{space}::Account")
        end

        it "says what was read, and reads no row, of a record the collector has taken" do
          collected
          found = origin { fx[:Issuer].new(account).number }

          expect(found).to include(kind: "stored_null", because: said_with_no_row("accounts.invoice_prefix", "Account"))
          expect(found[:writers].size).to eq 4
          expect(found).not_to include(:row)
        end

        it "records nothing of what it asks a record while it reads the request" do
          held = Trace.request("GET /report") do
            fx[:Issuer].new(account).number
          rescue NoMethodError => e
            before = logger.held(NilOrigin.most)
            Trace.nil_origin(e, root: @dir)
            [before, logger.held(NilOrigin.most)]
          end

          expect(held.last).to eq held.first
        end

        it "reads no row on a Ruby that cannot find an object by its id" do
          allow(ObjectSpace).to receive(:_id2ref).and_raise(NoMethodError)
          found = origin { fx[:Issuer].new(account).number }

          expect(found).to include(kind: "stored_null")
          expect(found).not_to include(:row)
        end

        it "claims nothing of an association that holds many" do
          expect(origin { fx[:Clerk].new(account: account).cards_name }).not_to include(:kind)
        end

        it "says what a nil handed to a constructor was when the index knows the method that returned it" do
          found = origin { fx[:Tagger].new.tag }

          expect(found).to include(
            kind: "set_in_request", index: "abc1234",
            upstream: { kind: "never_configured", reason: "ENV[\"NIL_FX_SECRET\"] is not set" }
          )
        end

        it "does not say where a constructor's nil came from when its line builds two, or spreads a hash" do
          [origin { fx[:Tagger].new.both }, origin { fx[:Tagger].new.keyed({ prefix: nil }) }].each do |found|
            expect(found).to include(kind: "set_in_request")
            expect(found).not_to include(:upstream)
          end
        end

        it "says what the index says of a raising line that calls the method twice" do
          expect(origin { fx[:Tagger].new.hosts })
            .to include(kind: "never_configured", because: "ENV[\"NIL_FX_HOST\"] is not set")
        end

        it "says a column read for many rows was NULL in the one read, as the index says of the line" do
          found = origin { fx[:Tagger].new.first_prefix }

          expect(found).to include(kind: "stored_null",
                                   because: said_with_no_row("accounts.invoice_prefix", "Account"))
          expect(found[:writers].size).to eq 4
        end

        context "with writes of other kinds" do
          let(:prefix_writers) do
            [{ "file" => "app/models/account.rb", "line" => 7, "how" => "assignment", "nil" => true },
             { "file" => "lib/tasks/load.rake", "line" => 5, "how" => "insert_all", "nil" => true },
             { "file" => "lib/tasks/fix.rake", "line" => 2, "how" => "update_columns" },
             { "file" => "lib/tasks/fill.rake", "line" => 8, "how" => "insert_all" },
             { "file" => "app/models/account.rb", "line" => 3, "how" => "callback", "nil" => true }]
          end

          context "when a row was made with a splat" do
            let(:prefix_writers) do
              [{ "file" => "app/services/signup.rb", "line" => 3, "how" => "create_open", "through" => "**extra" },
               { "file" => "app/services/invite.rb", "line" => 8, "how" => "create_open" }]
            end

            it "says the site may set the column, since the source does not show what the splat holds" do
              found = origin { fx[:Issuer].new(account).number }

              expect(found[:writers]).to eq [
                { file: "app/services/signup.rb", line: 3, how: "create_open", why: "may set it through `**extra`" },
                { file: "app/services/invite.rb", line: 8, how: "create_open", why: "may set it through a splat" }
              ]
            end
          end

          it "says what each does to the column" do
            found = origin { fx[:Issuer].new(account).number }

            expect(found[:writers].map { |site| site.values_at(:how, :why) }).to eq [
              ["insert_all", "inserts rows with no callback and without this column"],
              ["update_columns", "writes it, with no validation or callback"],
              ["insert_all", "inserts rows with no callback"],
              ["callback", "a callback of the model assigns it"],
              ["assignment", "assigns nil; the row was never updated"]
            ]
          end

          context "when the index says a write does not give nil" do
            let(:prefix_writers) do
              [{ "file" => "app/models/account.rb", "line" => 7, "how" => "assignment", "nil" => false },
               { "file" => "lib/tasks/fix.rake", "line" => 2, "how" => "update_all", "nil" => false },
               { "file" => "lib/tasks/load.rake", "line" => 5, "how" => "insert_all", "nil" => false }]
            end

            it "says what each does all the same" do
              found = origin { fx[:Issuer].new(account).number }

              expect(found[:writers].map { |site| site[:why] }).to eq [
                "writes it, with no validation or callback", "inserts rows with no callback",
                "assigns a value that can be nil; the row was never updated"
              ]
            end
          end

          context "when there are more than five" do
            let(:prefix_writers) do
              super() + [{ "file" => "app/models/account.rb", "line" => 4, "how" => "normalizes" }]
            end

            it "lists the five likeliest" do
              found = origin { fx[:Issuer].new(account).number }

              expect(found[:writers].map { |site| site[:how] })
                .to eq %w[insert_all update_columns insert_all callback normalizes]
            end
          end
        end

        it "claims nothing of a column that cannot be NULL, or of a method of a model that is no column" do
          row[:name] = nil
          expect(origin { fx[:Issuer].new(account).unknown }).not_to include(:kind)
          expect(origin { fx[:Issuer].new(account).shown_as }).not_to include(:kind)
          expect(origin { fx[:Issuer].new(account).coded }).not_to include(:kind)
        end

        it "says the key of an association is NULL when the row it would be read from is not known" do
          collected
          found = origin { fx[:Holder].new.tap { |held| held.take(account) }.owner_name }

          expect(found).to include(because: "accounts.owner_id could not be read: it is NULL, or set with no such row")
          expect(found[:writers].map { |site| site[:how] }).to eq %w[callback update]
          expect(found).not_to include(:kind)
          expect(origin { fx[:Holder].new.tap { |held| held.take(account) }.keeper_name }).not_to include(:because)
        end

        it "says the same, and claims no kind, of a key the request then handed to a constructor" do
          collected
          found = origin { fx[:Holder].new.tap { |held| held.take(account) }.owner_label }

          expect(found).to include(
            kind: "set_in_request",
            upstream: { reason: "accounts.owner_id could not be read: it is NULL, or set with no such row" }
          )
        end

        it "says the rest is not known without the file, and still finds what the request set" do
          NilOrigin.index = Index.load(File.join(@dir, "none.json"), root: @dir)

          expect(origin { fx[:Issuer].new(account).number })
            .to include(index: "none: run `ra nil_index` to build none.json")
          expect(origin { fx[:Issuer].new(account).number }).not_to include(:kind)
          expect(origin { fx[:Issuer].new(account).label }).to include(kind: "set_in_request")
        end
      end

      RSpec.describe Stored,
                     mutant_expression: %w[RuntimeAnalysis::Trace::NilOrigin* RuntimeAnalysis::Trace::Recorder*] do
        context "with the C wrapper", :extension do
          let(:mechanism) { :native }

          include_examples "finding a nil that came from a stored row"
        end

        context "with a wrapper written in Ruby", :extension do
          let(:mechanism) { :ruby }

          include_examples "finding a nil that came from a stored row"
        end
      end
    end
  end
end
