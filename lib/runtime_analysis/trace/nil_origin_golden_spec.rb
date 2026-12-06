# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "fileutils"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      module NilCrashFixture
        MODELS = {
          "account" => <<~RUBY, "formatter" => <<~RUBY, "report" => <<~RUBY
            class Account
              def display
                nickname
              end

              def nickname
                @nickname
              end

              def plan(code)
                code.upcase
              end
            end
          RUBY
            class Formatter
              def shout(text)
                text.upcase
              end
            end
          RUBY
            class Report
              def title(account)
                name = account.display
                name.upcase
              end

              def summary(account)
                name = account.nickname
                Formatter.new.shout(name)
              end

              def footer
                @footer.strip
              end

              def legacy(account)
                account.display.downcase
              end

              def fixed(account)
                account.display.strip
              end
            end
          RUBY
        }.freeze

        RECORD = <<~RUBY
          require "runtime_analysis"
          require "json"
          root = Dir.pwd
          RuntimeAnalysis.configure do |c|
            c.included = [File.join(root, "app")]
            c.recording_dir = File.join(root, "tmp/runtime_analysis")
            c.errors_only = true
            c.error_signal = :tracker
          end
          RuntimeAnalysis.start!
          Dir[File.join(root, "app/models/*.rb")].sort.each { |file| load file }
          requests = {
            "GET /title" => -> { Report.new.title(Account.new) },
            "GET /summary" => -> { Report.new.summary(Account.new) },
            "GET /footer" => -> { Report.new.footer },
            "GET /legacy" => -> { Report.new.legacy(Account.new) }
          }
          told = requests.to_h do |name, body|
            RuntimeAnalysis.request(name) do
              body.call
            rescue NoMethodError => e
              RuntimeAnalysis.keep_request
              [name, RuntimeAnalysis.nil_origin(e)]
            end
          end
          RuntimeAnalysis.finish!
          puts JSON.generate(told)
        RUBY

        RSpec.describe NilOrigin, "beside ra where_nil_blew_up", :golden do
          before(:all) do
            @root = File.realpath(Dir.mktmpdir("ra-golden"))
            MODELS.each do |name, source|
              FileUtils.mkdir_p(File.join(@root, "app/models"))
              File.write(File.join(@root, "app/models/#{name}.rb"), source)
            end
            @told = JSON.parse(run(RbConfig.ruby, "-I", Platform.lib, "-e", RECORD))
            quiet = { "RA_SERVER" => "off", "RA_TELEMETRY" => "0" }
            answer = run(ENV.fetch("RA_PRO"), "where_nil_blew_up", "--json", passes: [0, 1], env: quiet)
            @findings = JSON.parse(answer).fetch("blocks").select { |block| block["severity"] == "error" }
          end

          after(:all) { FileUtils.remove_entry(@root) }

          def run(*command, env: {}, passes: [0])
            out, err, status = Open3.capture3(env, *command, chdir: @root)
            raise "#{command.first} failed: #{err}#{out}" unless passes.include?(status.exitstatus)

            out
          end

          def finding_for(request)
            @findings.find { |finding| finding["detail"].first.end_with?(" from #{request}") }
          end

          def go_place(place, finding)
            file, line = place.split(":")
            file == finding.dig("location", "file") ? "line #{line}" : place
          end

          it "leaves a segment for each of the four requests, and ra finds a nil error in each" do
            expect(Dir.children(File.join(@root, "tmp/runtime_analysis")).grep(/\.\d+\.\d+\.\d+\z/).length).to eq 4
            expect(@findings.length).to eq 4
          end

          ["GET /title", "GET /summary", "GET /footer", "GET /legacy"].each do |request|
            describe request do
              let(:told) { @told.fetch(request) }
              let(:finding) { finding_for(request) }

              it "names the line that raised, the method it was in and the request as ra does" do
                location = finding["location"]

                expect(told["raised_at"]).to eq "#{location["file"]}:#{location["line"]}"
                expect(finding["detail"].first).to eq "in #{told["raised_in"]} · 1 time · from #{told["request"]}"
              end

              it "names the method the nil came from as ra does, or says as ra does that none was recorded" do
                from = told["returned_by"] && " from #{told["returned_by"]} (#{go_place(told["returned_at"],
                                                                                        finding)})"

                expect(finding["message"]).to eq "`#{told["called"]}` called on nil#{from}"
                untraced = "#{UNTRACED}: an instance variable, a hash lookup or a core method"
                expect(finding["detail"].drop(1)).to eq(from ? [] : [untraced])
              end

              it "lists the places the nil passed through as ra does, in the same order" do
                passed = finding.fetch("related", []).map { |hop| hop["message"].sub(/, called at .*\z/, "") }

                expect(told.fetch("passed_through", [])).to eq passed
              end
            end
          end
        end
      end
    end
  end
end
