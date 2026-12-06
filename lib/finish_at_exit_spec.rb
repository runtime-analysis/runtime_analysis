# frozen_string_literal: true

require "open3"
require "rbconfig"
require "tmpdir"

RSpec.describe "RuntimeAnalysis.finish_at_exit" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = File.realpath(dir)
      example.run
    end
  end

  let(:recording) { File.join(@dir, "rec") }

  let(:setup) do
    <<~RUBY
      require "runtime_analysis"
      require "fileutils"

      FileUtils.mkdir_p("app")
      File.write("app/exit_shop.rb", <<~SHOP)
        class ExitShop
          def title = nickname.upcase
          def nickname = @nickname
          def browse = LARGE.times { nickname }
        end
      SHOP

      RuntimeAnalysis.configure do |c|
        c.included = [File.expand_path("app")]
        c.recording_dir = "rec"
        c.errors_only = true
        c.error_signal = :raise
      end
      RuntimeAnalysis.start!
      RuntimeAnalysis.finish_at_exit
      load File.expand_path("app/exit_shop.rb")

      # A request this large is still with the writer thread when the program has nothing left to
      # do: without the hook it is left as a .part file and never becomes a segment.
      LARGE = 20_000

      def fail_request(name)
        RuntimeAnalysis.request(name) { ExitShop.new.tap(&:browse).title }
      rescue NoMethodError
        nil
      end
    RUBY
  end

  def run_program(body)
    Open3.capture3(RbConfig.ruby, *testing_load_path, "-e", setup + body, chdir: @dir)
  end

  def kept_by_pid
    segments = Dir.children(recording).grep(/\Aquery_parameters\.json\.\d+\.\d+\.\d+\z/)
    segments.group_by { |name| name.split(".")[2].to_i }.transform_values do |names|
      names.flat_map { |name| File.read(File.join(recording, name)).scan(%r{GET /\w+}) }
    end
  end

  it "writes a kept request when the program exits without finish!" do
    _out, err, status = run_program('fail_request("GET /title")')

    expect([err, status.success?]).to eq ["", true]
    expect(kept_by_pid.values).to eq [["GET /title"]]
  end

  it "writes it once when the app asked as well as the Railtie" do
    _out, err, status = run_program(%(RuntimeAnalysis.finish_at_exit\nfail_request("GET /title")))

    expect([err, status.success?]).to eq ["", true]
    expect(kept_by_pid.values).to eq [["GET /title"]]
  end

  it "has a forked worker write its own kept requests and none of its parent's" do
    out, err, status = run_program(<<~RUBY)
      fail_request("GET /parent")
      child = fork { fail_request("GET /child") }
      Process.wait(child)
      print Process.pid, " ", child
    RUBY
    parent, child = out.split.map(&:to_i)

    expect([err, status.success?]).to eq ["", true]
    expect(kept_by_pid).to eq(parent => ["GET /parent"], child => ["GET /child"])
  end

  it "leaves the program's exit as it was when closing the recording raises, and says so once" do
    _out, err, status = run_program(<<~RUBY)
      def RuntimeAnalysis.close_recording = raise(ArgumentError, "a value of the program's")
      fail_request("GET /title")
      exit 3
    RUBY

    expect(status.exitstatus).to eq 3
    expect(err).to include("ArgumentError at").and include("the program carries on")
    expect(err).not_to include("a value of the program's")
  end
end
