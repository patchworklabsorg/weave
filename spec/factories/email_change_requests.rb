# frozen_string_literal: true

# == Schema Information
#
# Table name: email_change_requests
# Database name: primary
#
#  id                         :bigint           not null, primary key
#  cancelled_at               :datetime
#  completed_at               :datetime
#  expires_at                 :datetime         not null
#  new_email_ciphertext       :text             not null
#  new_email_token_bidx       :string
#  new_email_token_ciphertext :text
#  new_email_verified_at      :datetime
#  old_email_ciphertext       :text             not null
#  old_email_token_bidx       :string           not null
#  old_email_token_ciphertext :text             not null
#  old_email_verified_at      :datetime
#  requested_from_ip          :string
#  created_at                 :datetime         not null
#  updated_at                 :datetime         not null
#  user_id                    :bigint           not null
#
# Indexes
#
#  index_email_change_requests_on_new_email_token_bidx  (new_email_token_bidx) UNIQUE
#  index_email_change_requests_on_old_email_token_bidx  (old_email_token_bidx) UNIQUE
#  index_email_change_requests_on_user_id               (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id)
#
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
