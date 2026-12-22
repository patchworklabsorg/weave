# frozen_string_literal: true

require "rails_helper"

RSpec.describe GithubStudentStatus do
  # A local server in place of GitHub, so the real request is under test.
  def answer(status, body, type: "application/json")
    server = TCPServer.new("127.0.0.1", 0)
    stub_const("GithubStudentStatus::URL", "http://127.0.0.1:#{server.addr[1]}/api/user")
    thread = Thread.new do
      socket = server.accept
      request = +""
      while (line = socket.gets) && line != "\r\n"
        request << line
      end
      socket.write("HTTP/1.1 #{status} X\r\nContent-Type: #{type}\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
      socket.close
      request
    end
    result = described_class.fetch("gh-token")
    [result, thread.value]
  ensure
    server&.close
  end

  it "reads the student status with the token" do
    result, request = answer(200, { student: true, faculty: false }.to_json)

    expect(result).to be(true)
    expect(request).to start_with("GET /api/user ").and match(/^Authorization: Bearer gh-token\r$/i)
    expect(answer(200, { student: false }.to_json).first).to be(false)
  end

  it "is unknown when GitHub refuses the token" do
    expect(answer(401, "").first).to be_nil
  end

  it "is unknown when the answer has no student status" do
    ["", "<html>", "[]", "{}", { student: "yes" }.to_json].each do |body|
      expect(answer(200, body).first).to be_nil
    end
  end

  it "is unknown when the answer has a charset that does not fit the body" do
    expect(answer(200, { student: true }.to_json, type: "application/json; charset=utf-16").first).to be_nil
  end

  it "is unknown when GitHub can't be reached" do
    port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
    stub_const("GithubStudentStatus::URL", "http://127.0.0.1:#{port}/api/user")

    expect(described_class.fetch("gh-token")).to be_nil
  end

  it "asks nothing without a token" do
    expect(Faraday).not_to receive(:get)

    expect(described_class.fetch(nil)).to be_nil
  end
end
