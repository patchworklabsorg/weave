# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Sign-in email limits", type: :request do
  let(:user) { create(:user, :verified) }

  # The limits count in fixed windows of time.
  before { freeze_time }

  # Sends eight requests, each with a different value for the fields that must
  # not matter, and returns the number of links that Weave made for the user.
  def links_after_eight_requests
    expect { 8.times { |n| yield "other#{n}@example.com" } }.not_to raise_error
    user.magic_links.count
  end

  {
    "user[email]"                       => ->(email) { { params: { user: { email: email } } } },
    "user[email] in JSON"               => ->(email) { { params: { user: { email: email } }, as: :json } },
    "email"                             => ->(email) { { params: { email: email } } },
    "email in JSON"                     => ->(email) { { params: { email: email }, as: :json } },
    "email in another JSON type"        => ->(email) { { params: { email: email }.to_json, headers: { "CONTENT_TYPE" => "text/x-json" } } },
    "email next to a false user[email]" => ->(email) { { params: { user: { email: false }, email: email }, as: :json } }
  }.each do |name, request|
    it "allows three links in five minutes for an address in #{name}" do
      expect(links_after_eight_requests { post send_magic_link_path, **request.call(user.email) }).to eq(3)
      expect(response).to have_http_status(:too_many_requests)
    end
  end

  %w[/login /auth/magic_link].each do |path|
    it "counts the address in the query string of #{path}, which Rails uses, and not the one in the form" do
      links = links_after_eight_requests do |other|
        post "#{path}?#{{ user: { email: user.email } }.to_query}", params: { user: { email: other } }
      end

      expect(links).to eq(3)
    end

    it "counts the address in the query string of #{path}, which Rails uses, and not the one in the JSON" do
      links = links_after_eight_requests do |other|
        post "#{path}?#{{ user: { email: user.email } }.to_query}", params: { user: { email: other } }, as: :json
      end

      expect(links).to eq(3)
    end

    it "counts requests to #{path} with an unknown format" do
      links = links_after_eight_requests { post "#{path}.a-b", params: { user: { email: user.email } } }

      expect(links).to eq(3)
    end

    ["", "foo"].each do |type|
      it "does not raise an error for #{path} with the content type #{type.inspect}" do
        expect { post path, headers: { "CONTENT_TYPE" => type } }.not_to raise_error
        expect(response).to have_http_status(:not_acceptable).or have_http_status(:unprocessable_content)
      end
    end
  end

  it "counts POST /login and POST /auth/magic_link together" do
    3.times { post login_path, params: { user: { email: user.email } } }
    post send_magic_link_path, params: { email: user.email }

    expect(response).to have_http_status(:too_many_requests)
  end

  it "limits one IP that asks for many addresses" do
    10.times { |n| post send_magic_link_path, params: { email: "member#{n}@example.com" } }
    expect(response).not_to have_http_status(:too_many_requests)

    post send_magic_link_path, params: { email: "member10@example.com" }

    expect(response).to have_http_status(:too_many_requests)
  end
end
