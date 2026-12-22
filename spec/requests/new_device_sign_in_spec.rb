# frozen_string_literal: true

require "rails_helper"

RSpec.describe "New-device sign-in email", type: :request do
  let(:user) { create(:user, :verified) }
  let(:chrome) { "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36" }

  def sign_in_with(fingerprint, user_agent: chrome, ip: "127.0.0.1")
    link = User::MagicLink.issue!(user)
    post confirm_magic_link_path(token: link.token), params: { fingerprint: },
         headers: { "User-Agent" => user_agent, "REMOTE_ADDR" => ip }
    expect(session[:user_id]).to eq(user.id)
  end

  def earlier_session(fingerprint: "known", at: 1.week.ago, last_seen_at: at)
    user.user_sessions.create!(session_token: SecureRandom.hex, fingerprint:, created_at: at,
                               last_seen_at:, expiration_at: at + 30.days)
  end

  def new_device_email
    ActionMailer::Base.deliveries.reverse.find { |sent| sent.subject.include?("New sign-in to your account") }
  end

  it "sends nothing for the first session of an account" do
    expect { sign_in_with("laptop") }.not_to have_enqueued_mail(UserMailer, :new_device_sign_in)
  end

  context "with an earlier session" do
    it "sends nothing for a known fingerprint" do
      earlier_session

      expect { sign_in_with("known") }.not_to have_enqueued_mail(UserMailer, :new_device_sign_in)
    end

    it "sends one email for a new fingerprint" do
      earlier_session

      expect { sign_in_with("new") }.to have_enqueued_mail(UserMailer, :new_device_sign_in).once
    end

    it "sends an email when the fingerprint is missing, even if an earlier one was missing too" do
      earlier_session(fingerprint: nil)

      expect { sign_in_with("") }.to have_enqueued_mail(UserMailer, :new_device_sign_in).once
    end

    it "sends an email when the fingerprint was last seen more than six months ago" do
      earlier_session(at: 7.months.ago)

      expect { sign_in_with("known") }.to have_enqueued_mail(UserMailer, :new_device_sign_in).once
    end

    it "counts from the last activity, not from the sign-in" do
      earlier_session(at: 7.months.ago, last_seen_at: 5.months.ago)

      expect { sign_in_with("known") }.not_to have_enqueued_mail(UserMailer, :new_device_sign_in)
    end

    it "does not count another member's use of the same device" do
      earlier_session
      create(:user, :verified).user_sessions.create!(session_token: SecureRandom.hex, fingerprint: "shared",
                                                     expiration_at: 1.day.from_now)

      expect { sign_in_with("shared") }.to have_enqueued_mail(UserMailer, :new_device_sign_in).once
    end

    it "tells the member the device, the place and where to end the session" do
      earlier_session
      place = Geocoder::Result::IpinfoIo.new("city" => "Boston", "region" => "Massachusetts", "country" => "US", "loc" => "42.36,-71.06")
      allow(Geocoder).to receive(:search).with("8.8.8.8", any_args).and_return([place])

      perform_enqueued_jobs { sign_in_with("new", ip: "8.8.8.8") }

      expect(user.user_sessions.last).to have_attributes(latitude: 42.36, longitude: -71.06)
      expect(new_device_email.to).to eq([user.email])
      [new_device_email.text_part, new_device_email.html_part].each do |part|
        expect(part.decoded).to include("Chrome 150 on macOS").and include("Boston, Massachusetts, US").and include("/profile/sessions")
      end
    end

    it "keeps the text of an unknown user agent out of the email" do
      earlier_session

      perform_enqueued_jobs { sign_in_with("new", user_agent: "Your account is locked, go to evil.example 1") }

      expect(new_device_email.text_part.decoded).to include("Unrecognized browser").and include("Approximate location: Unknown")
      expect(new_device_email.to_s).not_to include("evil.example")
    end
  end
end
