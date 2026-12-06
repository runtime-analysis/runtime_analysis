# frozen_string_literal: true

require "runtime_analysis"
require "runtime_analysis/trace/nil_origin/index"
require "json"
require "tmpdir"
require "fileutils"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      RSpec.describe Index, mutant_expression: "RuntimeAnalysis::Trace::NilOrigin*" do
        around do |example|
          Dir.mktmpdir do |dir|
            @root = File.realpath(dir)
            example.run
          end
        end

        let(:path) { File.join(@root, "config/runtime_analysis/nil_index.json") }
        let(:model_source) { "class Account < ApplicationRecord\nend\n" }
        let(:contents) do
          { version: 1, commit: "abc1234def", dirty: false, built_at: 1_795_850_600,
            files: { "app/models/account.rb" => blob(model_source), "app/jobs/sweep.rb" => blob("old\n") },
            returns: { "Lookups#secret" => [{ file: "app/models/account.rb", line: 3, kind: "never_configured",
                                              says: "ENV[\"API_SECRET\"] is not set" }],
                       "Sweep#run" => [{ file: "app/jobs/sweep.rb", line: 2, kind: "absent_key", says: "gone" }] },
            models: { "SuperUser" => { table: "super_users", columns: {} },
                      "User" => { table: "users", store: "active_record", columns: { "nickname" => { null: true } } },
                      "Account" => { table: "accounts", store: "active_record", audit: "paper_trail",
                                     columns: { "nickname" => { null: true, default: false },
                                                "owner_id" => { null: true, default: false } },
                                     assocs: { "owner" => { kind: "belongs_to", model: "User", key: "owner_id" } },
                                     enums: ["status"] },
                      "Billing::Plan" => { table: "plans", columns: {} },
                      "Admin::User" => { table: "admins", columns: {} },
                      "Legacy::Ledger" => { table: "old_ledgers", columns: {} },
                      "Billing::Ledger" => { table: "ledgers", columns: {} } },
            writes: { "Account" => { "nickname" => [
              { site: 1, file: "app/models/account.rb", line: 2, how: "callback", nil: true },
              { site: 2, file: "app/jobs/sweep.rb", line: 1, how: "update_all", nil: true },
              { site: 3, file: "db/seeds.rb", line: 9, how: "seed" }
            ] } },
            truncated: [] }
        end

        def blob(text) = Recording.blob_id(text)

        def write(file, text)
          FileUtils.mkdir_p(File.dirname(File.join(@root, file)))
          File.write(File.join(@root, file), text)
        end

        before do
          write("config/runtime_analysis/nil_index.json", JSON.generate(contents))
          write("app/models/account.rb", model_source)
          write("app/jobs/sweep.rb", "new\n")
        end

        subject(:index) { described_class.load(path, root: @root, revision: "abc1234def") }

        it "answers for a model, its columns, its associations and its enums" do
          expect(index.model("Account")).to include("table" => "accounts", "audit" => "paper_trail")
          expect(index.model("Nobody")).to be_nil
          expect(index.models_with("nickname")).to eq %w[Account User]
          expect(index.models_with("owner")).to eq ["Account"]
          expect(index.models_with("status")).to eq []
        end

        it "finds a model by its name, or by its name inside a namespace when one namespace has it" do
          expect(index.model_named("User")).to eq "User"
          expect(index.model_named("Plan")).to eq "Billing::Plan"
          expect(index.model_named("Ledger")).to be_nil
          expect(index.model_named("Nobody")).to be_nil
        end

        it "has nothing to say of a line when the file was written without any" do
          expect(index.sites(File.join(@root, "app/models/account.rb"), 2, "upcase")).to eq []
        end

        context "when it says why what a line calls a method on can be nil" do
          let(:contents) do
            here = { file: "app/models/account.rb", line: 2, says: "no such key" }
            super().merge(sites: { "app/models/account.rb:2" => [here.merge(called: "upcase", kind: "absent_key"),
                                                                 here.merge(called: "strip", kind: "stored_null")],
                                   "app/jobs/sweep.rb:1" => [{ called: "upcase", kind: "absent_key", says: "gone",
                                                               file: "app/jobs/sweep.rb", line: 1 }] })
          end

          it "leaves out what it has of a line that lacks something every such entry has" do
            %w[called kind file line says].each do |key|
              lacking = rewritten { |file| file["sites"]["app/models/account.rb:2"].each { |site| site.delete(key) } }

              expect(lacking.sites(File.join(@root, "app/models/account.rb"), 2, "upcase")).to eq []
            end
          end

          it "answers for the method called there, by the file's path under the root, unless the file has changed" do
            found = index.sites(File.join(@root, "app/models/account.rb"), 2, "upcase")

            expect(found.map { |site| site["kind"] }).to eq ["absent_key"]
            expect(index.sites(File.join(@root, "app/models/account.rb"), 3, "upcase")).to eq []
            expect(index.sites(File.join(@root, "app/jobs/sweep.rb"), 1, "upcase")).to eq []
          end
        end

        def rewritten
          file = JSON.parse(JSON.generate(contents))
          yield file
          File.write(path, JSON.generate(file))
          described_class.load(path, root: @root, revision: "abc1234def")
        end

        it "leaves out a write site that lacks its file, its line or how it writes" do
          %w[file line how].each do |key|
            lacking = rewritten { |file| file["writes"]["Account"]["nickname"].first.delete(key) }

            expect(lacking.writers("Account", "nickname").map { |site| site["file"] }).to eq ["db/seeds.rb"]
          end
        end

        it "leaves out why a method can return nil when that lacks its file, line, kind or words" do
          %w[file line kind says].each do |key|
            lacking = rewritten { |file| file["returns"]["Lookups#secret"].first.delete(key) }

            expect(lacking.returns("Lookups#secret")).to eq []
          end
        end

        it "answers for no model that lacks its table or its columns, and no association that lacks a part" do
          expect(index.association("Account", "owner")).to include("key" => "owner_id")
          expect(index.association("Account", "nickname")).to be_nil
          expect(index.association("Nobody", "owner")).to be_nil

          %w[table columns].each do |key|
            expect(rewritten { |file| file["models"]["Account"].delete(key) }.model("Account")).to be_nil
          end
          %w[kind model key].each do |key|
            lacking = rewritten { |file| file["models"]["Account"]["assocs"]["owner"].delete(key) }

            expect(lacking.association("Account", "owner")).to be_nil
          end
        end

        it "answers nothing of a part the file does not have, or has as null, and still answers the rest" do
          [->(file, part) { file.delete(part) }, ->(file, part) { file[part] = nil }].each do |cut|
            expect(rewritten { |file| cut.call(file, "models") }.model("Account")).to be_nil
            expect(rewritten { |file| cut.call(file, "models") }.model_named("Account")).to be_nil
            expect(rewritten { |file| cut.call(file, "models") }.models_with("nickname")).to eq []
            expect(rewritten { |file| cut.call(file, "returns") }.returns("Lookups#secret")).to eq []
            expect(rewritten { |file| cut.call(file, "writes") }.writers("Account", "nickname")).to eq []
            expect(rewritten { |file| cut.call(file, "files") }.writers("Account", "nickname").size).to eq 3
            expect(rewritten { |file| cut.call(file, "writes") }.model("Account")).to include("table" => "accounts")
          end
          expect(rewritten { |file| file["models"]["User"] = nil }.models_with("nickname")).to eq ["Account"]
        end

        it "loads the file the configuration names, and takes the running commit from it" do
          configuration = Trace.configuration
          configuration.nil_index = "elsewhere/nils.json"
          configuration.revision = "abc1234def"
          write("elsewhere/nils.json", File.read(path))
          FileUtils.rm(path)

          Dir.chdir(@root) do
            named = described_class.configured(configuration)

            expect(named.status).to eq "abc1234def"
            expect(named.returns("Lookups#secret").size).to eq 1
          end
        end

        it "loads the file `ra nil_index` writes when the configuration names none" do
          configuration = Trace.configuration
          configuration.revision = "fff9999"

          Dir.chdir(@root) do
            expect(described_class.configured(configuration).status)
              .to eq "stale: built from abc1234def, running fff9999"
          end
        end

        it "gives a column's write sites, likeliest first, from the files that are as they were indexed" do
          files = index.writers("Account", "nickname").map { |site| site["file"] }

          expect(files).to eq %w[app/models/account.rb db/seeds.rb]
          expect(index.stale_files).to eq ["app/jobs/sweep.rb"]
        end

        it "gives why a method can return nil, unless its file has changed since" do
          expect(index.returns("Lookups#secret").map { |found| found["kind"] }).to eq ["never_configured"]
          expect(index.returns("Sweep#run")).to eq []
          expect(index.returns("Nobody#here")).to eq []
        end

        it "leaves out what it has of a file that is gone" do
          FileUtils.rm(File.join(@root, "app/models/account.rb"))

          expect(index.returns("Lookups#secret")).to eq []
          expect(index.stale_files).to eq ["app/models/account.rb"]
        end

        it "says which commit it was built from when that is the one running, named in full or in short" do
          expect(index.status).to eq "abc1234def"
          expect(described_class.load(path, root: @root, revision: "abc1234").status).to eq "abc1234def"
          expect(described_class.load(path, root: @root, revision: "abc1234def0123").status).to eq "abc1234def"
        end

        context "when the file does not say which commit it was built from" do
          let(:contents) { super().except(:commit) }

          it "does not take it for the one running" do
            expect(index.status).to eq "stale: built from , running abc1234def"
          end
        end

        it "says so when the app runs another commit, and still answers" do
          stale = described_class.load(path, root: @root, revision: "fff9999")

          expect(stale.status).to eq "stale: built from abc1234def, running fff9999"
          expect(stale.model("Account")).not_to be_nil
        end

        it "reads the running commit from a REVISION file or the checkout's HEAD when it is not given" do
          write("REVISION", "abc1234def\n")
          expect(described_class.load(path, root: @root).status).to eq "abc1234def"

          FileUtils.rm(File.join(@root, "REVISION"))
          write(".git/HEAD", "ref: refs/heads/main\n")
          write(".git/refs/heads/main", "0123456789\n")
          expect(described_class.load(path, root: @root).status)
            .to eq "stale: built from abc1234def, running 0123456789"
        end

        it "reads the commit a detached HEAD holds" do
          write(".git/HEAD", "abc1234def0\n")

          expect(described_class.load(path, root: @root).status).to eq "abc1234def"
        end

        it "passes over a REVISION file with nothing in it" do
          write("REVISION", "\n")
          write(".git/HEAD", "fff9999\n")

          expect(described_class.load(path, root: @root).status).to eq "stale: built from abc1234def, running fff9999"
        end

        it "says the running commit is not known when nothing names it" do
          expect(described_class.load(path, root: @root).status).to eq "abc1234def, running commit not known"
        end

        it "answers nothing and says why when there is no file" do
          none = described_class.load(File.join(@root, "nowhere.json"), root: @root)

          expect(none.status).to eq "none: run `ra nil_index` to build nowhere.json"
          expect(none.model("Account")).to be_nil
          expect(none.writers("Account", "nickname")).to eq []
          expect(none.returns("Lookups#secret")).to eq []
        end

        it "refuses a file over the limit, one that is not JSON and one of a version it does not know" do
          stub_const("#{described_class}::BYTES", 10)
          expect(described_class.load(path, root: @root).status).to eq "none: nil_index.json is larger than 10 bytes"

          stub_const("#{described_class}::BYTES", File.size(path))
          expect(described_class.load(path, root: @root, revision: "abc1234def").status).to eq "abc1234def"

          [JSON.generate(contents)[0, 300], "{not json"].each do |cut_short|
            File.write(path, cut_short)
            expect(described_class.load(path, root: @root).status).to eq "none: nil_index.json does not read as JSON"
          end

          File.write(path, "[1]")
          expect(described_class.load(path, root: @root).status)
            .to eq "none: nil_index.json is of version , and this recorder reads 1"

          File.write(path, JSON.generate(contents.merge(version: 2)))
          expect(described_class.load(path, root: @root).status)
            .to eq "none: nil_index.json is of version 2, and this recorder reads 1"

          File.write(path, JSON.generate(contents.except(:version)))
          expect(described_class.load(path, root: @root).status)
            .to eq "none: nil_index.json is of version , and this recorder reads 1"
        end
      end
    end
  end
end
