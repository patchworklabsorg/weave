# frozen_string_literal: true

require "rails_helper"

RSpec.describe "New-device sign-in email", type: :request do
  let(:user) { create(:user, :verified) }
  let(:chrome) { "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36" }

  def sign_in_with(fingerprint, user_agent: chrome, ip: "127.0.0.1")
    link = User::MagicLink.issue!(user)
    post confirm_magic_link_path(token: link.token), params: { fingerprint:, timezone: "Asia/Tokyo" },
                                                     headers: { "User-Agent" => user_agent, "REMOTE_ADDR" => ip }
    expect(session[:user_id]).to eq(user.id)
  end

  def earlier_session(fingerprint: "known", at: 1.week.ago, last_seen_at: at)
    user.user_sessions.create!(session_token: SecureRandom.hex, fingerprint:, timezone: "America/New_York", created_at: at,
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

    it "sends an email again when the member revoked the device's latest session" do
      earlier_session(fingerprint: "laptop")
      intruder = earlier_session(fingerprint: "intruder", at: 1.day.ago)
      sign_in_with("laptop")
      delete session_path(intruder.public_id)
      expect(intruder.reload).to be_revoked_at

      expect { sign_in_with("intruder") }.to have_enqueued_mail(UserMailer, :new_device_sign_in).once
    end

    it "sends an email again when the member marked the device's ended session as not theirs" do
      earlier_session(fingerprint: "laptop")
      signed_out = earlier_session(fingerprint: "intruder", at: 1.day.ago)
      signed_out.update!(signed_out_at: 1.hour.ago, expiration_at: 1.hour.ago)
      sign_in_with("laptop")
      delete session_path(signed_out.public_id)
      expect(flash[:notice]).to eq("The session was marked as not yours.")

      expect { sign_in_with("intruder") }.to have_enqueued_mail(UserMailer, :new_device_sign_in).once
    end

    it "sends an email again when the member marked an older ended session of the device, and leaves other sessions alone" do
      emailed, later = [3, 2].map { |days| earlier_session(fingerprint: "intruder", at: days.days.ago) }
      [emailed, later].each { |ended| ended.update!(signed_out_at: ended.created_at + 1.hour, expiration_at: ended.created_at + 1.hour) }
      active = earlier_session(fingerprint: "intruder", at: 5.days.ago)
      no_fingerprint = earlier_session(fingerprint: nil, at: 40.days.ago)
      sign_in_with("laptop")
      delete session_path(emailed.public_id)

      expect([emailed, later].map(&:reload)).to all(be_revoked_at)
      expect([active, no_fingerprint].map { |kept| kept.reload.revoked_at }).to all(be_nil)
      expect { sign_in_with("intruder") }.to have_enqueued_mail(UserMailer, :new_device_sign_in).once
    end

    it "marks only the one session when it has no fingerprint" do
      marked, other = [40, 41].map { |days| earlier_session(fingerprint: nil, at: days.days.ago) }
      sign_in_with("laptop")
      delete session_path(marked.public_id)

      expect(marked.reload).to be_revoked_at
      expect(other.reload).not_to be_revoked_at
    end

    it "sends an email for the first sign-in after an unlock, even from a device known before the lock" do
      earlier_session(at: 40.days.ago)
      earlier_session(at: 1.day.ago)
      user.lock!
      user.unlock!

      expect { sign_in_with("known") }.to have_enqueued_mail(UserMailer, :new_device_sign_in).once
    end

    it "still emails about the first of two sign-ins at the same moment" do
      earlier_session
      first = earlier_session(fingerprint: "new", at: Time.current)
      earlier_session(fingerprint: "new", at: Time.current)

      expect(first.send(:new_device?)).to be(true)
    end

    it "sends nothing after a normal sign-out on the same device" do
      earlier_session
      sign_in_with("known")
      delete logout_path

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
        expect(part.decoded).to match(/E[SD]T/)
      end
    end

    it "keeps the coordinates of a session when the lookup has none" do
      no_place = Geocoder::Result::IpinfoIo.new("ip" => "203.0.113.77", "bogon" => true)
      allow(Geocoder).to receive(:search).and_return([no_place])

      kept = user.user_sessions.create!(session_token: SecureRandom.hex, ip: "203.0.113.77", latitude: 44.4759,
                                        longitude: -73.2121, expiration_at: 1.day.from_now)

      expect(kept).to have_attributes(latitude: 44.4759, longitude: -73.2121)
    end

    it "keeps the text of an unknown user agent out of the email" do
      earlier_session

      perform_enqueued_jobs { sign_in_with("new", user_agent: "Your account is locked call 800 555 0100") }

      expect(new_device_email.text_part.decoded).to include("Unrecognized browser").and include("Approximate location: Unknown")
      expect(new_device_email.to_s).not_to include("800 555")
    end
  end
end
