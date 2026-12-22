# frozen_string_literal: true

# A person who is responsible for one app. On /apps/:id/access they link
# access groups to the app and choose the names the app sees for them. To link
# a group they also need the link_apps permission on it (see GroupGrant).
#
# Only a superadmin names owners. An owner can't change the access policy or
# any other setting of the app.
# == Schema Information
#
# Table name: app_owners
# Database name: primary
#
#  id             :bigint           not null, primary key
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  application_id :bigint           not null
#  created_by_id  :bigint
#  user_id        :bigint           not null
#
# Indexes
#
#  index_app_owners_on_application_id_and_user_id  (application_id,user_id) UNIQUE
#  index_app_owners_on_created_by_id               (created_by_id)
#  index_app_owners_on_user_id                     (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (application_id => oauth_applications.id) ON DELETE => cascade
#  fk_rails_...  (created_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class AppOwner < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :aown

  has_paper_trail

  belongs_to :application, class_name: "Doorkeeper::Application", inverse_of: :app_owners
  belongs_to :user
  belongs_to :created_by, class_name: "User", optional: true

  validates :user_id, uniqueness: { scope: :application_id, message: "already owns this app" }
  validate :user_is_active, on: :create, if: :user

  private

  def user_is_active
    errors.add(:base, "#{user.full_name} can't sign in, so they can't own an app") unless user.can_authenticate?
  end

end
