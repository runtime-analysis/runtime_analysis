# frozen_string_literal: true

require "runtime_analysis"
require "runtime_analysis/trace/nil_origin/source"
require "tmpdir"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Source
        RSpec.describe Source, mutant_expression: "RuntimeAnalysis::Trace::NilOrigin*" do
          subject(:source) { described_class.new }

          around do |example|
            Dir.mktmpdir do |dir|
              @file = File.join(dir, "account.rb")
              example.run
            end
          end

          before { File.write(@file, <<~RUBY) }
            class Account
              attr_accessor :nickname, :plan
              attr_reader :owner

              def initialize(nickname, plan = nil, *rest, owner:, region: nil, tier: "free")
                @nickname = nickname
                @plan = plan
                @owner = owner
                @region = region
              end

              def region = @region

              def rename(to)
                return unless to

                @nickname = to
              end

              def wipe
                @nickname = nil
                @plan, @owner = nil, nil
                @region ||= "eu"
              end

              def title
                name = @nickname
                @footer.strip + name.upcase + owner.email.downcase
              end

              def memo
                @memo ||= 1
              end

              def peek
                @plan
                nil
              end

              def left = @left; def right = @right
              private attr_reader :secret
              singleton_class.attr_reader :mode
              attr_accessor :first,
                            :second

              def stamp(to)
                @nickname = to; return if to
                @plan = to
                return
              end

              def chain(account, handler)
                account
                  .nickname
                  .upcase
                handler.().strip
                log(downcase, @footer.downcase)
              end

              Hooks.before_save :set_banner
              helper_method :set_banner
              skip_before_action :set_banner
              before_action :set_banner, only: :show
              after_action :tidy
              around_action :wrap

              def guarded(to)
                @plan = to
              rescue ArgumentError
                nil
              end

              def copy
                name = @nickname
                @plan = name
              end

              def from_class = Account.blank.squish + ::Billing::Account.blank.squeeze
            end
          RUBY

          def assigned(line, name)
            source.assigned_in(@file, line, name).map do |found|
              [found.ivar, found.line, found.param&.name, found.nil_literal, found.always]
            end
          end

          describe "#read_by" do
            it "is the instance variable an attr_reader or attr_accessor hands back" do
              expect(source.read_by(@file, 2, :plan)).to eq "@plan"
              expect(source.read_by(@file, 3, :owner)).to eq "@owner"
            end

            it "is the instance variable a method's whole body reads" do
              expect(source.read_by(@file, 12, :region)).to eq "@region"
            end

            it "is nothing for a writer, a method that does more, or a line with no such method" do
              expect(source.read_by(@file, 2, :plan=)).to be_nil
              expect(source.read_by(@file, 31, :memo)).to be_nil
              expect(source.read_by(@file, 35, :peek)).to be_nil
              expect(source.read_by(@file, 4, :region)).to be_nil
              expect(source.read_by(@file, 4, :secret)).to be_nil
            end

            it "tells two methods written on one line apart by their names" do
              expect(source.read_by(@file, 40, :left)).to eq "@left"
              expect(source.read_by(@file, 40, :right)).to eq "@right"
            end

            it "finds an attr_reader that is the argument of another call, or is written over two lines" do
              expect(source.read_by(@file, 41, :secret)).to eq "@secret"
              expect(source.read_by(@file, 43, :first)).to eq "@first"
              expect(source.read_by(@file, 44, :second)).to eq "@second"
            end

            it "is nothing for an attr_reader that another object was asked to define" do
              expect(source.read_by(@file, 42, :mode)).to be_nil
            end
          end

          describe "#assigned_in" do
            it "is the parameter each instance variable is assigned from, with where the parameter sits" do
              expect(assigned(5, :initialize)).to eq [
                ["@nickname", 6, :nickname, false, true], ["@plan", 7, :plan, false, true],
                ["@owner", 8, :owner, false, true], ["@region", 9, :region, false, true]
              ]
              params = source.assigned_in(@file, 5, :initialize).map(&:param)
              expect(params.map { |param| [param.keyword, param.index, param.default_nil] })
                .to eq [[false, 0, nil], [false, 1, true], [true, nil, nil], [true, nil, true]]
            end

            it "takes an attr_writer for an assignment from its one argument" do
              expect(assigned(2, :plan=)).to eq [["@plan", 2, :value, false, true]]
              expect(assigned(3, :owner=)).to eq []
            end

            it "says when an assignment follows a return, and so may not have run" do
              expect(assigned(14, :rename)).to eq [["@nickname", 17, :to, false, false]]
            end

            it "does not take an assignment under a rescue to have run, or a local variable for a parameter" do
              expect(assigned(67, :guarded)).to eq [["@plan", 68, :to, false, false]]
              expect(assigned(73, :copy)).to eq [["@plan", 75, nil, false, true]]
            end

            it "takes an assignment to have run when the only returns are after it, on its line or below" do
              expect(assigned(46, :stamp)).to eq [["@nickname", 47, :to, false, true], ["@plan", 48, :to, false, false]]
            end

            it "counts a parameter that is taken apart in its place among the others" do
              File.write(@file, "class Pair\n  def initialize((left, right), label)\n    @label = label\n  end\nend\n")

              expect(source.assigned_in(@file, 2, :initialize).map { |found| found.param.index }).to eq [1]
            end

            it "leaves a method written inside another to itself" do
              File.write(@file, <<~RUBY)
                class Account
                  def install
                    @installed = true
                    def reset
                      @nickname = nil
                    end
                    [1].each { def wipe = @plan = nil }
                  end
                end
              RUBY

              expect(assigned(2, :install)).to eq [["@installed", 3, nil, false, true]]
              expect(assigned(4, :reset)).to eq [["@nickname", 5, nil, true, true]]
            end

            it "tells a nil written in the source from any other value" do
              expect(assigned(20, :wipe)).to eq [["@nickname", 21, nil, true, true], ["@plan", 22, nil, false, false],
                                                 ["@owner", 22, nil, false, false], ["@region", 23, nil, false, false]]
            end
          end

          describe "#receiver_at" do
            it "is what the named method was called on at a line" do
              expect(source.receiver_at(@file, 28, "strip")).to eq [:ivar, "@footer"]
              expect(source.receiver_at(@file, 28, "upcase")).to eq [:local, "name"]
              expect(source.receiver_at(@file, 28, "downcase")).to eq [:call, "email", [:call, "owner", nil]]
            end

            it "is nothing when the line has no such call" do
              expect(source.receiver_at(@file, 27, "strip")).to be_nil
            end

            it "takes a call to be on the line its name is on, or where it starts when it has no name" do
              expect(source.receiver_at(@file, 55, "upcase")).to eq [:call, "nickname", [:local, "account"]]
              expect(source.receiver_at(@file, 53, "upcase")).to be_nil
              expect(source.receiver_at(@file, 56, "call")).to eq [:local, "handler"]
            end

            it "says a call was made on a constant, which is no object of one" do
              expect(source.receiver_at(@file, 78, "squish")).to eq [:call, "blank", [:constant]]
              expect(source.receiver_at(@file, 78, "squeeze")).to eq [:call, "blank", [:constant]]
            end

            it "passes over a call of that name made on nothing" do
              expect(source.receiver_at(@file, 57, "downcase")).to eq [:ivar, "@footer"]
            end

            it "reads each tag of a template on the line it is on" do
              view = File.join(File.dirname(@file), "show.html.erb")
              File.write(view, <<~ERB)
                <h1><%= @title.strip %></h1>
                <p>
                  <%- if @user.name.present? -%><%= @user.name.upcase %>
                </p>
              ERB

              expect(source.receiver_at(view, 1, "strip")).to eq [:ivar, "@title"]
              expect(source.receiver_at(view, 3, "upcase")).to eq [:call, "name", [:ivar, "@user"]]
              expect(source.receiver_at(view, 3, "present?")).to eq [:call, "name", [:ivar, "@user"]]
              expect(source.receiver_at(view, 2, "strip")).to be_nil
            end

            it "has nothing to say of a template in a language it does not read" do
              view = File.join(File.dirname(@file), "show.html.haml")
              File.write(view, "%h1= @title.strip\n")

              expect(source.receiver_at(view, 1, "strip")).to be_nil
            end

            it "does not read a file that is neither Ruby nor ERB, whatever bytes it holds" do
              view = File.join(File.dirname(@file), "show.html.slim")
              File.binwrite(view, "\xFF <%= @title.strip %>\n")

              expect(source.receiver_at(view, 1, "strip")).to be_nil
            end
          end

          describe "#argument_at" do
            before { File.write(@file, <<~RUBY) }
              account.nickname = profile.name
              account.plan = nil
              Account.new(name, owner: card.holder, region: nil)
              super(name); @log = Log.new
              Account.build(lookup => card.holder, region: nil)
            RUBY

            let(:first) { Param.new(:nickname, false, 0, false) }

            it "is what a writer was given" do
              expect(source.argument_at(@file, 1, "nickname=", first)).to eq [:call, "name", [:call, "profile", nil]]
              expect(source.argument_at(@file, 2, "plan=", first)).to eq [:nil]
            end

            it "is what a call was given for a parameter, by place or by keyword" do
              owner = Param.new(:owner, true, nil, false)
              region = Param.new(:region, true, nil, true)

              expect(source.argument_at(@file, 3, "new", first)).to eq [:call, "name", nil]
              expect(source.argument_at(@file, 3, "new", owner)).to eq [:call, "holder", [:call, "card", nil]]
              expect(source.argument_at(@file, 3, "new", region)).to eq [:nil]
              expect(source.argument_at(@file, 5, "build", region)).to eq [:nil]
            end

            it "is nothing for the one call of that name on the line when it was given no arguments" do
              expect(source.argument_at(@file, 4, "new", first)).to be_nil
            end
          end

          describe "a parameter that can be left out" do
            it "says whether that gives nil, a value written in the source, or something worked out" do
              File.write(@file, <<~RUBY)
                class A
                  def set(a = nil, b = 1, c = now, d: :x)
                    @a = a
                    @b = b
                    @c = c
                    @d = d
                  end
                end
              RUBY

              defaults = source.assigned_in(@file, 2, :set).map { |found| found.param.default_nil }
              expect(defaults).to eq [true, false, nil, false]
            end
          end

          it "reads a file of its limit and none larger" do
            stub_const("#{described_class}::MOST_BYTES", File.size(@file))
            expect(source.read_by(@file, 2, :plan)).to eq "@plan"

            stub_const("#{described_class}::MOST_BYTES", File.size(@file) - 1)
            expect(described_class.new.read_by(@file, 2, :plan)).to be_nil
          end

          it "reads no more files than its limit, and goes on answering for those it read" do
            other = "#{@file}.other.rb"
            File.write(other, File.read(@file))
            stub_const("#{described_class}::MOST_FILES", 1)

            expect(source.read_by(@file, 2, :plan)).to eq "@plan"
            expect(source.read_by(other, 2, :plan)).to be_nil
            expect(source.read_by(@file, 3, :owner)).to eq "@owner"
          end

          it "reads a rake file as Ruby" do
            tasks = File.join(File.dirname(@file), "accounts.rake")
            File.write(tasks, File.read(@file))

            expect(source.read_by(tasks, 2, :plan)).to eq "@plan"
          end

          it "finds the line that hands a method to a callback, among other lines that name it" do
            expect(source.declared(@file, :set_banner)).to eq [63, "before_action :set_banner, only: :show"]
            expect(source.declared(@file, :tidy)).to eq [64, "after_action :tidy"]
            expect(source.declared(@file, :wrap)).to eq [65, "around_action :wrap"]
            expect(source.declared(@file, :wipe)).to be_nil
          end

          it "has nothing to say of a file that is gone" do
            expect(source.read_by("#{@file}.gone", 2, :plan)).to be_nil
            expect(source.assigned_in(nil, 2, :plan)).to eq []
            expect(source.assigned_in(nil, 2, :plan=)).to eq []
          end

          it "names no parameter of a method an attr_accessor defines" do
            expect(source.param(@file, 2, :plan=, "value")).to be_nil
            expect(source.param_at(@file, 2, :plan=, 0)).to be_nil
          end
        end
      end
    end
  end
end
