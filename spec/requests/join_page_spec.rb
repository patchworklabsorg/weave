# frozen_string_literal: true

require "rails_helper"

# The signup page of one source (see OnboardingScenarios).
RSpec.describe "Join pages", type: :request do
  def sign_up_at(path, **extra)
    post path, params: { user: { first_name: "Ada", last_name: "Lovelace", email: "ada@example.com", birthday: "1990-12-10", **extra } }
    User.find_by(email: "ada@example.com")
  end

  it "shows the texts and the fields of the page, and posts back to it" do
    get join_path("staff")

    expect(response.body).to include("Join the Patchwork Labs staff", "Legal first name", 'action="/join/staff"')
    expect(response.body).not_to include("How did you hear about Patchwork?")
  end

  it "remembers the page and gives no role" do
    user = sign_up_at(join_path("board"), legal_first_name: "Augusta", legal_last_name: "King")

    expect(user.signup_scenario).to eq("board")
    expect(user.legal_full_name).to eq("Augusta King")
    expect(user.role_keys).to be_empty
    expect(user.groups.map(&:slug)).to eq(["everyone"])
  end

  it "keeps no page for a normal signup, and takes only the fields its form asks for" do
    user = sign_up_at(signup_path, legal_first_name: "Augusta", signup_scenario: "staff")

    expect(user.signup_scenario).to be_nil
    expect(user.legal_first_name).to be_nil
  end

  it "shows the same page again after an error" do
    sign_up_at(join_path("staff"), birthday: "")

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Join the Patchwork Labs staff", 'action="/join/staff"')
  end

  it "sends an unknown page to the normal signup" do
    get "/join/nope"
    expect(response).to redirect_to(signup_path)

    expect(sign_up_at("/join/nope")).to be_nil
    expect(response).to redirect_to(signup_path)
  end

  it "shows the page to an admin" do
    member = create(:user, :verified, signup_scenario: "contractor")
    sign_in_via_magic_link(create(:user, :admin, :verified))

    get admin_user_path(member)

    expect(response.body).to include("Signed up at", "/join/contractor")
  end

  it "counts under the signup rate limit" do
    limited = lambda do |path, method = "POST"|
      Rack::Attack.signup_post?(Rack::Attack::Request.new(Rack::MockRequest.env_for(path, method:)))
    end

    expect(["/signup", "/signup.json", "/signup.a-b", "/signup/", "/join/staff", "/join/staff.html", "/join//staff/"].map(&limited)).to all(be(true))
    expect(limited.call("/join/staff", "GET")).to be(false)
    expect(limited.call("/slack")).to be(false)
  end
end
