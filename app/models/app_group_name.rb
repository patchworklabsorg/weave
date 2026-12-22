# frozen_string_literal: true

# The name one app sees for one group in the groups claim, in place of the
# group's slug. The app gets names only when its uses_group_claim_names is on,
# and then every linked group must have one (see OauthApplicationGroupNames).
#
# A name lives as long as the link: LinksGroupToApp removes it with the last
# grant or role that links the group to the app.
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
