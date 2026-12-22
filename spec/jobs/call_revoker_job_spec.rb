# frozen_string_literal: true

require "rails_helper"

RSpec.describe CallRevokerJob do
  include ActiveJob::TestHelper

  let(:sign_in) { create(:app_sign_in, email_shared: true) }
  let(:revoker) { create(:application_revoker, application:) }
  let(:call) { RevokerCall.start(sign_in, reason: "access_removed") }
  let(:requests) { [] }

  before do
    Flipper.enable(:session_revokers)
    revoker
    application.update!(access_policy: "restricted")
    call
    clear_enqueued_jobs
  end


  delegate :user, :application, to: :sign_in

  # The app answers with `result`. `requests` keeps what Weave sent.
  def answer(**result)
    allow(OutboundPost).to receive(:call) do |url, headers:, body:|
      requests << { url:, headers:, body: }
      result
    end
  end

  it "sends a signed event and ends the sign-in on a 2xx answer" do
    answer(status: 204, body: "")
    described_class.perform_now(call)

    requests.sole => { url:, headers:, body: }
    signature = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', revoker.secret, "#{headers['X-Weave-Timestamp']}.#{body}")}"
    expect(url).to eq(revoker.url)
    expect(headers).to include("X-Weave-Signature" => signature, "X-Weave-Event-Id" => call.public_id)
    expect(JSON.parse(body)).to eq(
      "id" => call.public_id, "type" => "app_access.revoked", "created_at" => call.created_at.iso8601(3),
      "data" => { "sub" => user.p_id, "email" => user.email, "client_id" => application.uid, "reason" => "access_removed" }
    )
    expect(call.reload).to have_attributes(status: "delivered", attempts: 1, subject: nil, email: nil)
    expect(sign_in.reload.ended_at).to be_present
  end

  it "retries a failed attempt and keeps the sign-in open" do
    answer(status: 503, body: "down")

    expect { described_class.perform_now(call) }.to have_enqueued_job(described_class).with(call)

    expect(call.reload).to have_attributes(status: "pending", attempts: 1, subject: user.p_id)
    expect(call.response).to eq("status" => 503, "body" => "down")
    expect(sign_in.reload.ended_at).to be_nil
  end

  it "gives up after the last attempt, clears the member's data and keeps the sign-in open" do
    answer(error: "Net::ReadTimeout")

    perform_enqueued_jobs(only: described_class) { described_class.perform_later(call) }

    expect(call.reload).to have_attributes(status: "failed", attempts: CallRevokerJob::ATTEMPTS, subject: nil, email: nil)
    expect(sign_in.reload.ended_at).to be_nil
  end

  it "cancels the call when the member has access again" do
    answer(status: 200)
    ApplicationAccessGrant.create!(application:, grantee: user)

    described_class.perform_now(call)

    expect(requests).to be_empty
    expect(call.reload).to be_cancelled
    expect(sign_in.reload.ended_at).to be_nil
  end

  it "keeps the call for later when the flag is off" do
    answer(status: 200)
    Flipper.disable(:session_revokers)

    described_class.perform_now(call)

    expect(requests).to be_empty
    expect(call.reload).to have_attributes(status: "pending", attempts: 0, subject: user.p_id)
  end

  it "runs one call at a time for each app, after jobs with the default priority" do
    other = RevokerCall.start_test(create(:application_revoker, application: create(:app_sign_in).application), user)
    job = described_class.new(call)

    expect(job.concurrency_limit).to eq(1)
    expect(job.concurrency_key).to eq(described_class.new(RevokerCall.start_test(revoker, user)).concurrency_key)
    expect(job.concurrency_key).not_to eq(described_class.new(other).concurrency_key)
    expect(job.priority).to be > 0
  end

  it "keeps a sign-in open that started after the call was made" do
    answer(status: 200)
    sign_in.update!(last_signed_in_at: 1.minute.from_now)

    described_class.perform_now(call)

    expect(call.reload).to be_delivered
    expect(sign_in.reload.ended_at).to be_nil
  end

  it "still calls the app after the account is deleted" do
    answer(status: 200)
    weave_id = user.p_id
    user.destroy!

    described_class.perform_now(RevokerCall.find(call.id))

    expect(JSON.parse(requests.sole[:body]).dig("data", "sub")).to eq(weave_id)
    expect(call.reload).to be_delivered
  end

  it "logs a request it can't build as a failed attempt" do
    allow(Revokers::Webhook).to receive(:request).and_raise(KeyError, "no key")

    expect { described_class.perform_now(call) }.to have_enqueued_job(described_class)
    expect(call.reload.response["error"]).to include("no key")
  end
end
