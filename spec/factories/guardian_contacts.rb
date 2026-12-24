# frozen_string_literal: true

# == Schema Information
# Schema version: 20261222200000
#
# Table name: guardian_contacts
# Database name: primary
#
#  id                   :bigint           not null, primary key
#  asked_at             :datetime
#  confirmed_at         :datetime
#  email_ciphertext     :text
#  monthly_reports      :boolean          default(FALSE), not null
#  name_ciphertext      :text
#  reports_chosen_at    :datetime
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  added_by_id          :bigint
#  reports_chosen_by_id :bigint
#  user_id              :bigint           not null
#
# Indexes
#
#  index_guardian_contacts_on_added_by_id           (added_by_id)
#  index_guardian_contacts_on_reports_chosen_by_id  (reports_chosen_by_id)
#  index_guardian_contacts_on_user_id               (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (added_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (reports_chosen_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
FactoryBot.define do
  factory :guardian_contact do
    user factory: %i[user verified minor]
    name { "Grace Hopper" }
    sequence(:email) { |n| "parent#{n}@example.org" }

    trait :confirmed do
      confirmed_at { 1.day.ago }
    end

    trait :wants_reports do
      confirmed
      monthly_reports { true }
      reports_chosen_at { 1.day.ago }
    end
  end
end
