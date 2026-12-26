# frozen_string_literal: true

require "rails_helper"

# In production a request comes through Cloudflare and Traefik
# (config/client_ip.rb). X-Forwarded-For ends with the edge that Traefik saw.
# These requests also have the Docker gateway in it, as behind Thruster.
RSpec.describe "Client address", type: :request do
  let(:client) { "203.0.113.7" }
  let(:other_client) { "198.51.100.23" }
  let(:forged) { "6.6.6.6" }
  let(:edge) { "172.68.10.20" }
  let(:gateway) { "172.18.0.1" }

  def through_cloudflare(address, sent_by_client: nil, **extra)
    chain = [sent_by_client, address, edge, gateway].compact.join(", ")
    { "X-Forwarded-For" => chain, "CF-Connecting-IP" => address }.merge(extra)
  end

  def address_of(headers)
    get login_path, headers: headers
    request.remote_ip
  end

  def counted_as(address)
    get login_path, headers: through_cloudflare(address)
    Rack::Attack.client(Rack::Attack::Request.new(request.env))
  end

  it "is the client behind Cloudflare" do
    expect(address_of(through_cloudflare(client))).to eq(client)
  end

  it "is the client behind an edge that connects over IPv6" do
    ["2606:4700::6810:1", "2a06:98c0:3600::103", "::ffff:172.68.10.20"].each do |ipv6_edge|
      headers = { "X-Forwarded-For" => "#{client}, #{ipv6_edge}", "CF-Connecting-IP" => client }
      expect(address_of(headers)).to eq(client)
    end
  end

  it "is the tailnet address of a request over the tailnet" do
    expect(address_of("X-Forwarded-For" => "100.64.1.2, #{gateway}", "CF-Connecting-IP" => forged)).to eq("100.64.1.2")
  end

  it "ignores the addresses that a client writes itself" do
    expect(address_of(through_cloudflare(client, sent_by_client: "10.9.9.9, #{forged}"))).to eq(client)
    expect(address_of(through_cloudflare(client, "Client-IP" => forged))).to eq(client)
    expect(address_of(through_cloudflare(client, "Forwarded" => "for=#{forged};host=evil.example"))).to eq(client)
    expect(request.host).not_to eq("evil.example")
    expect(request.ip).not_to eq(forged)
  end

  it "ignores CF-Connecting-IP on a request that did not come through Cloudflare" do
    expect(address_of("X-Forwarded-For" => "#{client}, #{gateway}", "CF-Connecting-IP" => forged)).to eq(client)
  end

  it "is one address for every request from a Cloudflare Worker" do
    expect(address_of(through_cloudflare(client, "CF-Worker" => "example.com"))).to eq(ClientIp::WORKER)
    expect(address_of("X-Forwarded-For" => "162.158.1.1, #{gateway}", "CF-Connecting-IP" => forged, "CF-Worker" => "")).to eq(ClientIp::WORKER)
  end

  it "ignores CF-Worker on a request that did not come through Cloudflare" do
    expect(address_of("X-Forwarded-For" => "#{client}, #{gateway}", "CF-Worker" => "example.com")).to eq(client)
  end

  it "is the edge when CF-Connecting-IP is not an address" do
    expect(address_of(through_cloudflare(client, "CF-Connecting-IP" => "not-an-ip"))).to eq(edge)
  end

  it "is the peer when there are no proxy headers" do
    get login_path, env: { "REMOTE_ADDR" => client }

    expect(request.remote_ip).to eq(client)
  end

  it "counts one IPv6 network as one client" do
    expect(counted_as("2001:db8:1:2::1")).to eq(counted_as("2001:db8:1:2:ffff::9"))
    expect(counted_as("2001:db8:1:2::1")).not_to eq(counted_as("2001:db8:1:3::1"))
  end

  it "gives each client behind the same edge its own limit" do
    freeze_time
    post_login = ->(address) { post login_path, params: { user: { email: "#{SecureRandom.hex(4)}@example.com" } }, headers: through_cloudflare(address) }

    11.times { post_login.call(client) }
    expect(response).to have_http_status(:too_many_requests)

    post_login.call(other_client)
    expect(response).not_to have_http_status(:too_many_requests)
  end
end
