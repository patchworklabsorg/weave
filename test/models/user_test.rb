# frozen_string_literal: true

# == Schema Information
#
# Table name: users
# Database name: primary
#
#  id                        :bigint           not null, primary key
#  acknowledged_over_13_at   :datetime
#  birthday_ciphertext       :text
#  code_of_conduct_exempt    :boolean          default(FALSE), not null
#  confirmation_sent_at      :datetime
#  confirmation_token        :string
#  developer_mode            :boolean          default(FALSE), not null
#  directory_linked_at       :datetime
#  directory_object_guid     :string
#  email_bidx                :string           not null
#  email_ciphertext          :text             not null
#  email_confirmed_at        :datetime
#  first_name                :string           not null
#  last_name                 :string           not null
#  legal_first_name          :string
#  legal_last_name           :string
#  locked_at                 :datetime
#  onboarding_step           :string
#  password_digest           :string           not null
#  phone_number_ciphertext   :text
#  pronouns                  :string
#  referral_source           :string
#  referral_source_detail    :string
#  role                      :integer          default("user"), not null
#  seen_keyboard_hints       :string           default([]), not null, is an Array
#  session_duration_seconds  :integer          default(2592000), not null
#  signup_scenario           :string
#  slack_birthday_ciphertext :text
#  slack_city                :string
#  slack_coc_accepted_at     :datetime
#  slack_coc_messages        :jsonb            not null
#  slack_coc_requested_at    :datetime
#  slack_cost_center         :string
#  slack_country             :string
#  slack_department          :string
#  slack_display_name        :string
#  slack_division            :string
#  slack_github              :string
#  slack_invited_at          :datetime
#  slack_joined_at           :datetime
#  slack_linkedin            :string
#  slack_membership          :string           default("pending"), not null
#  slack_organization        :string
#  slack_phone_ciphertext    :text
#  slack_profile_image_url   :string
#  slack_profile_synced_at   :datetime
#  slack_pronouns            :string
#  slack_role_description    :text
#  slack_start_date          :date
#  slack_state               :string
#  slack_status_emoji        :string
#  slack_status_text         :string
#  slack_title               :string
#  slack_website             :string
#  status                    :enum             default("active"), not null
#  created_at                :datetime         not null
#  updated_at                :datetime         not null
#  manager_id                :bigint
#  p_id                      :string           not null
#  slack_id                  :string
#  slack_manager_id          :string
#  webauthn_id               :string
#
# Indexes
#
#  index_users_on_confirmation_token  (confirmation_token) UNIQUE
#  index_users_on_email               (email) UNIQUE
#  index_users_on_email_bidx          (email_bidx) UNIQUE
#  index_users_on_manager_id          (manager_id)
#  index_users_on_p_id                (p_id) UNIQUE
#  index_users_on_webauthn_id         (webauthn_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (manager_id => users.id)
#
require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "user can have a birthday" do
    user = User.new(
      first_name: "John",
      last_name: "Doe",
      email: "john@example.com",
      password: "Password123!",
      birthday: Date.parse("1990-01-15")
    )

    assert_equal Date.parse("1990-01-15"), user.birthday
  end

  test "birthday is optional" do
    user = User.new(
      first_name: "Jane",
      last_name: "Doe",
      email: "jane@example.com",
      password: "Password123!"
    )

    assert_nil user.birthday
    assert user.valid?
  end

  test "in_slack_workspace? is true when a slack_id is set, even without an invite" do
    user = User.new(slack_id: "U09E8DF4QBA")

    assert user.in_slack_workspace?
    assert_nil user.slack_invited_at
  end

  test "in_slack_workspace? is false without a slack_id" do
    user = User.new(slack_invited_at: Time.current)

    assert_not user.in_slack_workspace?
  end

  test "slack_member? needs full membership, not only a slack_id" do
    assert_not User.new(slack_id: "U09E8DF4QBA").slack_member?
    assert User.new(slack_id: "U09E8DF4QBA", slack_membership: "member").slack_member?
  end

end
