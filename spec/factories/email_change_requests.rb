# frozen_string_literal: true

FactoryBot.define do
  factory :email_change_request do
    user factory: %i[user verified]
    old_email { user.email }
    new_email { create(:email_address, :confirmed, user:).email }
    old_email_token { EmailChangeRequest.new_token }
    expires_at { EmailChangeRequest::EXPIRATION.from_now }

    trait :approved do
      old_email_verified_at { Time.current }
      new_email_token { EmailChangeRequest.new_token }
    end
  end
end
