# frozen_string_literal: true

require "rails_helper"

RSpec.describe Verification do
  it "has a public id" do
    expect(create(:verification).public_id).to start_with("verif_")
  end

  it "has no column for a video or a recording of the call" do
    expect(described_class.column_names.grep(/video|recording|record_url/)).to be_empty
  end

  it "has no column for a value from the ID" do
    expect(described_class.column_names.grep(/number|legal_name|birth|dob|country|gender/)).to be_empty
  end

  describe "validations" do
    it "needs an image for a document call" do
      verification = build(:verification, id_document: nil)

      expect(verification).not_to be_valid
      expect(verification.errors[:id_document]).to be_present
    end

    it "accepts only image and PDF files" do
      verification = build(:verification, id_document: Rack::Test::UploadedFile.new(
        Rails.root.join("spec/fixtures/files/not_an_image.txt"), "text/plain"
      ))

      expect(verification).not_to be_valid
      expect(verification.errors[:id_document]).to be_present
    end

    it "needs a known document type and method" do
      expect(build(:verification, document_type: "library_card")).not_to be_valid
      expect(build(:verification, verification_method: "selfie")).not_to be_valid
    end

    it "no longer accepts \"other\" for a new attempt" do
      expect(build(:verification, document_type: "other")).not_to be_valid
    end

    it "keeps an older attempt with \"other\" valid" do
      verification = create(:verification)
      verification.update_column(:document_type, "other") # rubocop:disable Rails/SkipsModelValidations

      expect(verification.reload).to be_valid
    end

    it "needs no image for a digital ID call" do
      expect(build(:verification, verification_method: "digital_id_call", document_type: nil, id_document: nil)).to be_valid
    end
  end

  it "stores the image encrypted" do
    verification = create(:verification)
    plain = Rails.root.join("spec/fixtures/files/id_document.png").binread
    blob = verification.id_document.blob

    stored = blob.service.download(blob.key)

    expect(stored).not_to eq(plain)
    expect(verification.id_document.download).to eq(plain)
  end

  describe "the decision" do
    it "can't change after it is recorded" do
      verification = create(:verification, :verified)

      expect(verification.update(decision_reason: "Changed later")).to be(false)
      expect(verification.errors[:base]).to include("The decision can't change after it is recorded")
    end

    it "needs a written reason" do
      verification = build(:verification, :verified, decision_reason: "")

      expect(verification).not_to be_valid
    end
  end

  describe "#retry_available_at" do
    it "is the decision plus the configured cooldown for a fail" do
      verification = create(:verification, :failed, decided_at: Time.zone.local(2026, 10, 1, 12))

      expect(verification.retry_available_at).to eq(Time.zone.local(2026, 10, 1, 12) + VerificationSettings.failed_call_cooldown)
    end

    it "is nil for any other state" do
      expect(create(:verification, :verified).retry_available_at).to be_nil
    end
  end

  it "lists the chain of attempts, newest first" do
    first = create(:verification, :failed)
    second = create(:verification, :failed, user: first.user, previous_attempt: first)
    third = create(:verification, user: first.user, previous_attempt: second)

    expect(third.chain).to eq([third, second, first])
  end
end
