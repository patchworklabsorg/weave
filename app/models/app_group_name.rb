# frozen_string_literal: true

# The name one app sees for one group in the groups claim, in place of the
# group's slug. The app gets names only when its uses_group_claim_names is on,
# and then every linked group must have one (see OauthApplicationGroupNames).
#
# A name lives as long as the link: LinksGroupToApp removes it with the last
# grant or role that links the group to the app.
# == Schema Information
#
# Table name: app_group_names
# Database name: primary
#
#  id             :bigint           not null, primary key
#  claim_name     :string           not null
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  application_id :bigint           not null
#  group_id       :bigint           not null
#
# Indexes
#
#  index_app_group_names_on_application_id_and_claim_name  (application_id,claim_name) UNIQUE
#  index_app_group_names_on_application_id_and_group_id    (application_id,group_id) UNIQUE
#  index_app_group_names_on_group_id                       (group_id)
#
# Foreign Keys
#
#  fk_rails_...  (application_id => oauth_applications.id) ON DELETE => cascade
#  fk_rails_...  (group_id => groups.id) ON DELETE => cascade
#
class AppGroupName < ApplicationRecord
  has_paper_trail

  CLAIM_NAME_FORMAT = /\A[a-z][a-z0-9_-]*\z/

  belongs_to :application, class_name: "Doorkeeper::Application", inverse_of: :app_group_names
  belongs_to :group

  validates :claim_name, presence: true, length: { maximum: 64 }, uniqueness: { scope: :application_id, message: "is already the name of another group" }
  validates :claim_name, format: { with: CLAIM_NAME_FORMAT, message: "must start with a letter and use only lowercase letters, digits, - and _" },
                         allow_blank: true
  validates :group_id, uniqueness: { scope: :application_id }

end
