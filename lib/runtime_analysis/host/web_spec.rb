# frozen_string_literal: true

require "json"
require "runtime_analysis/web"

module RuntimeAnalysis
  module Host
    RSpec.describe Web do
      let(:stats) { { running: true, dropped: 2, streams: 3, disabled: 0, recorded: 40, skipped: 960 } }

      before { allow(RuntimeAnalysis).to receive(:stats).and_return(stats) }

      def request(path, verb = "GET")
        described_class.call("REQUEST_METHOD" => verb, "PATH_INFO" => path)
      end

      it "answers /stats with what the recorder is doing in this process, as JSON" do
        status, headers, body = request("/stats")

        expect(status).to eq 200
        expect(headers).to eq("content-type" => "application/json", "cache-control" => "no-store")
        expect(JSON.parse(body.join, symbolize_names: true)).to eq stats
      end

      it "answers the same at the mount point itself, with or without the slash" do
        expect([request(""), request("/")].map(&:first)).to eq [200, 200]
      end

      it "answers a HEAD with the headers and no body" do
        status, headers, body = request("/stats", "HEAD")

        expect([status, headers["content-type"], body]).to eq [200, "application/json", []]
      end

      it "gives each response headers of its own, for the middleware above to add to" do
        request("/stats")[1]["x-request-id"] = "abc"

        expect(request("/stats")[1]).not_to include("x-request-id")
      end

      it "says nothing is there for any other path" do
        expect(request("/recordings")).to eq [404, { "content-type" => "text/plain" }, ["Not found\n"]]
      end

      it "only reads: anything but GET and HEAD is refused" do
        expect(request("/stats", "POST")).to eq [405, { "allow" => "GET, HEAD" }, []]
      end

      it "is a Rack app, so a router can mount it and a middleware stack can run it" do
        expect(described_class).to respond_to(:call)
        expect(request("/stats").last).to respond_to(:each)
      end
    end

    RSpec.describe "Host.web", mutant_expression: "RuntimeAnalysis::Host.web" do
      it "is the Rack app the root names RuntimeAnalysis::Web" do
        expect(Host.web).to be Web
      end
    end
  end
end
