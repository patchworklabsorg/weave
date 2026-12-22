# frozen_string_literal: true

# == Schema Information
#
# Table name: account_merges
# Database name: primary
#
#  id                    :bigint           not null, primary key
#  completed_at          :datetime
#  expires_at            :datetime         not null
#  merged_confirmed_at   :datetime
#  reason                :text             not null
#  status                :string           default("pending"), not null
#  summary               :jsonb            not null
#  survivor_confirmed_at :datetime
#  created_at            :datetime         not null
#  updated_at            :datetime         not null
#  completed_by_id       :bigint
#  merged_p_id           :string           not null
#  merged_user_id        :bigint           not null
#  requested_by_id       :bigint
#  survivor_id           :bigint           not null
#
# Indexes
#
#  index_account_merges_on_completed_by_id  (completed_by_id)
#  index_account_merges_on_merged_user_id   (merged_user_id)
#  index_account_merges_on_requested_by_id  (requested_by_id)
#  index_account_merges_on_survivor_id      (survivor_id)
#  index_account_merges_one_alias           (merged_p_id) UNIQUE WHERE ((status)::text = 'completed'::text)
#  index_account_merges_one_pending         (merged_user_id) UNIQUE WHERE ((status)::text = 'pending'::text)
#
# Foreign Keys
#
#  fk_rails_...  (completed_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (requested_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (survivor_id => users.id) ON DELETE => cascade
#
FactoryBot.define do
  factory :account_merge do
    survivor factory: %i[user verified]
    merged_user factory: %i[user verified]
    requested_by factory: %i[user superadmin verified]
    reason { "Same person: confirmed on a call." }

    trait :confirmed do
      survivor_confirmed_at { 1.hour.ago }
      merged_confirmed_at { 1.hour.ago }
    end
  end
end
