# frozen_string_literal: true

# A member's sign-in to an OAuth app: one row for each member and app.
#
# Most apps read the ID token once and then keep their own session, which
# Weave can't see. The row says that such a session can exist. It is open
# while `ended_at` is empty. Token rows can't say this: they are revoked, by
# Weave or by the app, while the session goes on.
#
# `subject` is the `sub` the app got at the last sign-in, because an admin can
# give a member a new Weave ID later. A refresh is not a sign-in: the session
# in the app still has the old ID. `email_shared` is true once the app got
# a token with the `email` scope.
#
# == Schema Information
#
# Table name: app_sign_ins
# Database name: primary
#
#  id                 :bigint           not null, primary key
#  email_shared       :boolean          default(FALSE), not null
#  ended_at           :datetime
#  first_signed_in_at :datetime         not null
#  last_signed_in_at  :datetime         not null
#  subject            :string           not null
#  created_at         :datetime         not null
#  updated_at         :datetime         not null
#  application_id     :bigint           not null
#  user_id            :bigint           not null
#
# Indexes
#
#  index_app_sign_ins_on_application_id              (application_id)
#  index_app_sign_ins_on_user_id_and_application_id  (user_id,application_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (application_id => oauth_applications.id) ON DELETE => cascade
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class AppSignIn < ApplicationRecord
  belongs_to :user
  belongs_to :application, class_name: "Doorkeeper::Application"

  scope :open, -> { where(ended_at: nil) }

  class << self
    # Notes the sign-in behind a token that Weave just issued (a code exchange
    # or a refresh). It opens an ended row again. One statement, so two token
    # requests at the same time can't collide.
    def record!(token, refresh: false)
      return if token.resource_owner_id.nil? || token.application_id.nil?

      now = Time.current
      row = {
        user_id: token.resource_owner_id, application_id: token.application_id,
        subject: User.where(id: token.resource_owner_id).pick(:p_id),
        email_shared: token.scopes.exists?("email"), first_signed_in_at: now, last_signed_in_at: now
      }
      upsert(row, unique_by: [:user_id, :application_id], on_duplicate: Arel.sql(<<~SQL.squish)) # rubocop:disable Rails/SkipsModelValidations
        subject = #{refresh ? "app_sign_ins.subject" : "excluded.subject"},
        email_shared = app_sign_ins.email_shared OR excluded.email_shared,
        last_signed_in_at = excluded.last_signed_in_at,
        ended_at = NULL,
        updated_at = excluded.last_signed_in_at
      SQL
    end

  end

end
