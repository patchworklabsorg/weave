# frozen_string_literal: true

FactoryBot.define do
  factory :verification do
    user factory: %i[user verified]
    verification_method { "document_call" }
    document_type { "passport" }
    id_document { Rack::Test::UploadedFile.new(Rails.root.join("spec/fixtures/files/id_document.png"), "image/png") }

    trait :pre_review do
      status { "pre_review" }
      pre_reviewer factory: %i[user identity_team]
      pre_review_started_at { 1.hour.ago }
    end

    trait :awaiting_call do
      status { "awaiting_call" }
      pre_reviewer factory: %i[user identity_team]
      pre_review_started_at { 2.days.ago }
      pre_reviewed_at { 1.day.ago }
    end

    trait :call_scheduled do
      status { "call_scheduled" }
      pre_reviewer factory: %i[user identity_team]
      pre_review_started_at { 2.days.ago }
      pre_reviewed_at { 1.day.ago }
      call_scheduled_for { 1.hour.from_now }
    end

    trait :verified do
      status { "verified" }
      verifier factory: %i[user identity_team]
      age_consistent { true }
      region_consistent { true }
      decision_reason { "Face matched the ID on the call." }
      decided_at { 1.day.ago }
    end

    trait :failed do
      status { "failed" }
      verifier factory: %i[user identity_team]
      age_consistent { true }
      region_consistent { true }
      decision_reason { "The ID on the call was not the uploaded ID." }
      decided_at { 1.day.ago }
    end
  end

  factory :break_glass_record do
    verification
    user { verification.user }
    requested_by factory: %i[user identity_team]
    reason { "Fraud report: check the stored document." }
    requester_public_key { Base64.strict_encode64(KeyCustody::Crypto.generate_key_pair.last) }
  end
end
