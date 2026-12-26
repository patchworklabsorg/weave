# frozen_string_literal: true

require "rails_helper"

# Regression coverage for a lockout that had no template behind it.
#
# EmailConfirmationsController#show has always been the destination
# ApplicationController#authenticate_user! sends unconfirmed users to, but
# app/views/email_confirmations/ never existed. Rails answers a missing template
# with 406 Not Acceptable, so signing in with an unconfirmed account bounced
# every request to a page that itself 406'd — a closed loop with no way out and
# no error anyone could act on. 58 of 59 accounts were in that state.
RSpec.describe "Email confirmations", type: :request do
  let(:user) { create(:user, :unverified) }

  def login(user)
    sign_in_via_magic_link(user)

    # Following a magic link confirms the address, which is the whole point of
    # it — but this file is about what a session that is *not* confirmed sees,
    # so put the account back in that state after establishing the session.
    # reload first: the request confirmed the account through a different
    # instance, so without it the assignment below looks like a no-op and never
    # reaches the database.
    user.reload.update!(email_confirmed_at: nil)
  end

  describe "GET /email_confirmation" do
    before { login(user) }

    it "renders the confirmation page rather than 406ing" do
      get email_confirmation_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Confirm your email")
      expect(response.body).to include(user.email)
    end

    it "offers a way to resend, so the page is not a dead end" do
      user.update!(confirmation_sent_at: 1.hour.ago)

      get email_confirmation_path

      expect(response.body).to include("Resend confirmation email")
      expect(response.body).to include(resend_email_confirmation_path)
    end

    it "says to wait instead of offering a resend that would be rate limited" do
      user.update!(confirmation_sent_at: Time.current)

      get email_confirmation_path

      expect(response.body).not_to include("Resend confirmation email")
      expect(response.body).to include("in a few minutes")
    end

    it "sends an already-confirmed user on to the app" do
      user.verify_email

      get email_confirmation_path

      expect(response).to redirect_to(root_path)
    end
  end

  # The turbo_stream branch of #resend replaces the "resend_section" node by id,
  # which only works if the partial's outermost element carries it.
  describe "POST /email_confirmation/resend" do
    before do
      login(user)
      user.update!(confirmation_sent_at: 1.hour.ago)
    end

    it "renders a replaceable resend_section for a turbo_stream request" do
      post resend_email_confirmation_path, headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("resend_section")
    end

    it "redirects back to the confirmation page for a plain request" do
      post resend_email_confirmation_path

      expect(response).to redirect_to(email_confirmation_path)
    end

    it "sends a sign-in link that confirms the address, also in the browser that is signed in" do
      token = nil
      allow(MagicLinkJob).to receive(:perform_later) { |_user, link_token| token = link_token.raw }

      post resend_email_confirmation_path

      get magic_link_login_path(token:)
      expect(response).to have_http_status(:ok)
      expect(user.reload).not_to be_email_verified

      post confirm_magic_link_path(token:)
      expect(user.reload).to be_email_verified
    end

    it "sends one email in five minutes, also for a member whose row is not valid" do
      user.update_columns(last_name: "") # rubocop:disable Rails/SkipsModelValidations
      expect(MagicLinkJob).to receive(:perform_later).once

      2.times { post resend_email_confirmation_path }

      expect(flash[:alert]).to include("Please wait 5 minutes")
    end

    it "sends one email for two requests at the same time" do
      stale = User.find(user.id)
      expect(MagicLinkJob).to receive(:perform_later).once

      expect(user.resend_confirmation_link).to be(true)
      expect(stale.resend_confirmation_link).to be(false)
    end

    it "does not say that an email was sent when it was not" do
      allow(MagicLinkJob).to receive(:perform_later)
      allow(User::MagicLink).to receive(:issue!).and_raise(ActiveRecord::RecordInvalid.new(User::MagicLink.new))

      post resend_email_confirmation_path

      expect(flash[:notice].to_s).not_to include("has been sent")
      expect(flash[:alert]).to include("could not send")
      expect(user.reload.confirmation_period_valid?).to be(false)
    end

    it "keeps the notice for a member who confirmed in another tab" do
      user.verify_email

      post resend_email_confirmation_path, headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(response).to redirect_to(root_path)
      get root_path
      follow_redirect! while response.redirect?
      expect(response.body).to include("Your email is already confirmed.")
    end

    it "says 1 minute, not 1 minutes" do
      user.update!(confirmation_sent_at: 270.seconds.ago)

      post resend_email_confirmation_path

      expect(flash[:alert]).to include("wait 1 minute before")
    end
  end
end
