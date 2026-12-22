# frozen_string_literal: true

require "rails_helper"

# A primary email change needs a passkey, then the old address, then the new
# one (see EmailChangeRequest).
RSpec.describe "Changing the primary email", type: :request do
  include ActiveJob::TestHelper

  let(:user) { create(:user, :verified, email: "old@example.com") }
  let(:address) { create(:email_address, :confirmed, user:, email: "new@example.com") }
  let(:client) { fake_passkey_client }

  def assertion(passkey_client: client, owner: user)
    post make_primary_options_email_addresses_path, as: :json
    passkey_assertion(passkey_client, response.parsed_body.fetch("challenge"), user: owner.reload)
  end

  def start_change(credential: assertion)
    patch make_primary_email_address_path(address), params: { credential: }
  end

  # The path of the link in the newest email to an address.
  def link_sent_to(email)
    mail = ActionMailer::Base.deliveries.reverse.find { |delivery| delivery.to == [email] }
    mail.text_part.decoded[/\/email_change\/[\w-]+/]
  end

  context "when signed in" do
    before { sign_in_via_magic_link(user) }

    it "starts with a link to the old address only" do
      register_passkey(user, client:)

      perform_enqueued_jobs { start_change }

      expect(response).to redirect_to(edit_profile_path)
      expect(user.reload.email).to eq("old@example.com")
      expect(user.email_change_requests.sole.requested_from_ip).to be_present
      expect(link_sent_to("old@example.com")).to be_present
      expect(ActionMailer::Base.deliveries.map(&:to)).not_to include(["new@example.com"])
    end

    it "sends a member with no passkey to add one" do
      patch make_primary_email_address_path(address)

      expect(response).to redirect_to(passkeys_path)
      expect(EmailChangeRequest.count).to eq(0)
    end

    it "refuses a request with no passkey answer" do
      register_passkey(user, client:)

      start_change(credential: "")

      expect(flash[:alert]).to match(/timed out/)
      expect(EmailChangeRequest.count).to eq(0)
    end

    it "refuses the passkey of another account" do
      register_passkey(user, client:)
      other = create(:user, :verified)
      other_client = fake_passkey_client
      register_passkey(other, client: other_client)

      start_change(credential: assertion(passkey_client: other_client, owner: other))

      expect(flash[:alert]).to match(/belongs to this account/)
      expect(EmailChangeRequest.count).to eq(0)
    end

    it "uses each passkey answer once" do
      register_passkey(user, client:)
      credential = assertion
      start_change(credential:)

      expect { start_change(credential:) }.not_to change(EmailChangeRequest, :count)
    end

    it "refuses an unconfirmed address and the address of another member" do
      register_passkey(user, client:)
      address.update!(confirmed_at: nil)
      start_change
      expect(flash[:alert]).to match(/Only a confirmed address/)

      patch make_primary_email_address_path(create(:email_address, :confirmed)), params: { credential: assertion }
      expect(flash[:alert]).to eq("Email address not found.")
      expect(EmailChangeRequest.count).to eq(0)
    end

    it "does not change the email through the profile form" do
      patch update_profile_path, params: { user: { first_name: "Ada", email: "hijack@example.com" } }

      expect(user.reload.first_name).to eq("Ada")
      expect(user.email).to eq("old@example.com")
    end

    it "shows the passkey hint, then the button, then the open request" do
      address
      get edit_profile_path
      expect(response.body).to include("add a passkey")
      expect(response.body).not_to include("Make primary")

      register_passkey(user, client:)
      get edit_profile_path
      expect(response.body).to include("Make primary")

      EmailChangeRequest.start!(user, new_email: address.email)
      get edit_profile_path
      expect(response.body).to include("Your primary email changes to")
    end

    it "allows 3 requests an hour for each IP" do
      3.times { patch make_primary_email_address_path(address) }
      expect(response).to have_http_status(:found)

      patch make_primary_email_address_path(address)
      expect(response).to have_http_status(:too_many_requests)
    end
  end

  # The links work in a browser that is not signed in.
  context "when the old address opens its link" do
    before { perform_enqueued_jobs { EmailChangeRequest.start!(user, new_email: address.email) } }

    let(:link) { link_sent_to("old@example.com") }

    it "changes nothing until the button is pressed" do
      get link

      expect(response.body).to include("Approve change", "Cancel change")
      expect(user.email_change_requests.sole).not_to be_old_email_verified
    end

    it "approves, and sends the new address its own link" do
      perform_enqueued_jobs { patch link }

      expect(user.reload.email).to eq("old@example.com")
      expect(link_sent_to("new@example.com")).not_to eq(link)
      follow_redirect!
      expect(response.body).to include("You approved this change.")
    end
  end

  context "when the new address opens its link" do
    let(:link) do
      row = create(:email_change_request, :approved, user:, new_email: address.email)
      email_change_path(token: row.new_email_token)
    end

    it "changes nothing until the button is pressed" do
      get link

      expect(response.body).to include("Confirm new email", "Cancel change")
      expect(user.reload.email).to eq("old@example.com")
    end

    it "changes the email, and keeps the old address as a secondary one" do
      patch link

      expect(user.reload.email).to eq("new@example.com")
      expect(user.email_addresses.find_by(email: "old@example.com")).not_to be_primary
      follow_redirect!
      expect(response.body).to include("The primary email was changed.")
    end

    it "explains when old account data is not valid" do
      user.update_columns(first_name: "") # rubocop:disable Rails/SkipsModelValidations
      patch link

      expect(user.reload.email).to eq("old@example.com")
      expect(flash[:alert]).to match(/some account details are not valid/)
    end

    it "tells the old address" do
      perform_enqueued_jobs { patch link }

      expect(ActionMailer::Base.deliveries.last).to have_attributes(to: ["old@example.com"], subject: /Your primary email was changed/)
    end
  end

  describe "the links" do
    let(:request_row) { create(:email_change_request, :approved, user:, new_email: address.email) }

    it "cancels from either link" do
      [:old_email_token, :new_email_token].each do |token|
        row = create(:email_change_request, :approved, user:, new_email: address.email)
        delete email_change_path(token: row.public_send(token))

        expect(row.reload).to be_cancelled
        follow_redirect!
        expect(response.body).to include("This change was cancelled.")
      end
    end

    it "does not complete the change with the link of the old address" do
      patch email_change_path(token: request_row.old_email_token)

      expect(user.reload.email).to eq("old@example.com")
    end

    it "refuses an unknown link" do
      get email_change_path(token: "nope")

      expect(response).to redirect_to(login_path)
    end

    it "allows 10 requests in 5 minutes for each IP" do
      10.times { get email_change_path(token: "nope") }
      expect(response).to have_http_status(:found)

      get email_change_path(token: "nope")
      expect(response).to have_http_status(:too_many_requests)
    end
  end

  it "refuses an admin who impersonates the member" do
    register_passkey(user, client:)
    sign_in_via_magic_link(create(:user, :owner, :verified))
    post impersonate_admin_user_path(user)

    post make_primary_options_email_addresses_path, as: :json
    expect(response).to have_http_status(:forbidden)

    patch make_primary_email_address_path(address)
    expect(flash[:alert]).to match(/while impersonating/)
    expect(EmailChangeRequest.count).to eq(0)
  end
end
