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

  describe "a password sign-in" do
    def sign_in(**fields) = post(login_path, params: { user: { email: user.email, **fields } })

    it "does not use up the email links of the address" do
      4.times { sign_in(password: "wrong") }
      expect(response).not_to have_http_status(:too_many_requests)

      expect { post send_magic_link_path, params: { user: { email: user.email } } }.to change(user.magic_links, :count).by(1)
    end

    it "keeps its own limit" do
      travel_to Time.zone.at(Time.current.to_i / 900 * 900) + 1.second
      6.times do
        sign_in(password: "wrong")
        travel 21.seconds
      end

      expect(response).to have_http_status(:too_many_requests)
      expect(response.headers["RateLimit-Limit"]).to eq("5")
    end

    # Four requests, so the limit of 5 in 20 seconds for an address does not answer.
    {
      "a blank password"               => { user: { password: "" } },
      "a password of spaces"           => { user: { password: " " } },
      "a password outside of \"user\"" => { password: "x", user: {} }
    }.each do |name, fields|
      it "gets no more email links with #{name}" do
        4.times { post login_path, params: fields.deep_merge(user: { email: user.email }) }

        expect(response.headers["RateLimit-Limit"]).to eq("3")
        expect(user.magic_links.count).to eq(3)
      end
    end
  end

  describe "the answer over the limit" do
    def refused(accept)
      travel_to Time.zone.at(Time.current.to_i / 300 * 300) + 1.minute
      4.times { post login_path, params: { user: { email: user.email } }, headers: { "Accept" => accept } }
      expect(response).to have_http_status(:too_many_requests)
      expect(response.headers["RateLimit-Limit"]).to eq("3")
    end

    it "is a page with the time to wait and a link to sign in, for a browser" do
      refused("text/html,application/xhtml+xml,*/*;q=0.8")

      page = Nokogiri::HTML(response.body)
      expect(response.media_type).to eq("text/html")
      expect(page.text).to include("Wait 4 minutes")
      expect(page.at_css("a[href='/login']")).to be_present
    end

    ["application/json", "*/*", nil, "text/vnd.turbo-stream.html, text/html, application/xhtml+xml"].each do |accept|
      it "is JSON for a client that accepts #{accept.inspect}" do
        refused(accept)

        expect(response.media_type).to eq("application/json")
        expect(response.parsed_body).to eq("error" => "Rate limit exceeded. Please try again later.", "retry_after" => 300)
      end
    end

    { "/oauth/token" => "application/json", "/oauth/introspect" => "application/json", "/oauth/authorize" => "text/html" }.each do |path, type|
      it "is #{type} at #{path} for a client that accepts HTML" do
        travel_to Time.zone.at(Time.current.to_i / 60 * 60) + 1.second
        61.times { post path, headers: { "Accept" => "text/html, image/gif, image/jpeg, *; q=.2, */*; q=.2" } }

        expect(response).to have_http_status(:too_many_requests)
        expect(response.media_type).to eq(type)
      end
    end
  end
end
