# frozen_string_literal: true

# A person who helps to manage a member's OAuth app (see DeveloperApps). The
# owner invites an email address. The invitation belongs to no account until a
# member who confirmed that address accepts it: only then is user_id set.
#
# Change the status only through DeveloperAppInvitations.
# == Schema Information
#
# Table name: developer_app_collaborators
# Database name: primary
#
#  id               :bigint           not null, primary key
#  accepted_at      :datetime
#  email_bidx       :string           not null
#  email_ciphertext :text             not null
#  invited_at       :datetime         not null
#  status           :string           default("pending"), not null
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  application_id   :bigint           not null
#  invited_by_id    :bigint
#  user_id          :bigint
#
# Indexes
#
#  index_developer_app_collaborators_on_email_bidx     (email_bidx)
#  index_developer_app_collaborators_on_invited_by_id  (invited_by_id)
#  index_developer_app_collaborators_on_user_id        (user_id)
#  index_developer_app_collaborators_one_accepted      (application_id,user_id) UNIQUE WHERE ((status)::text = 'accepted'::text)
#  index_developer_app_collaborators_one_per_email     (application_id,email_bidx) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (application_id => oauth_applications.id) ON DELETE => cascade
#  fk_rails_...  (invited_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class DeveloperAppCollaborator < ApplicationRecord
  include AASM
  include EncodedIds::HashidIdentifiable
  include PublicParamLookup

  set_public_id_prefix :dcol

  # The address stays out of the versions: it can belong to someone who has no
  # Weave account, and nothing would ever delete it there. So does the account
  # id of the person who invited. The event names are the ones
  # DeveloperAppInvitations sets. No times: PaperTrail can't load one from its
  # YAML (DeveloperAppActivity reads the object).
  has_paper_trail skip: [:email, :email_ciphertext, :email_bidx, :invited_by_id, :invited_at, :accepted_at, :created_at, :updated_at]

  belongs_to :application, class_name: "Doorkeeper::Application", inverse_of: :collaborators
  belongs_to :user, optional: true
  belongs_to :invited_by, class_name: "User", optional: true

  # The person can have no Weave account. DeveloperAppInvitations puts the
  # address in lowercase first: the blind index finds only an exact match.
  has_encrypted :email
  blind_index :email
  validates :email, presence: true, uniqueness: { scope: :application_id }
  validates_email_format_of :email
  validates :user, presence: true, if: :accepted?

  # The people who count against the limit of an app.
  scope :current, -> { where(status: %w[pending accepted]) }
  # The open invitations of a member: those to an address they confirmed.
  scope :pending_for, ->(user) { pending.where(email: user.email_addresses.confirmed.pluck(:email)) }

  aasm column: :status, whiny_persistence: true do
    state :pending, initial: true
    state :accepted
    state :declined
    state :cancelled
    state :removed

    event :accept do
      transitions from: :pending, to: :accepted
    end

    event :decline do
      transitions from: :pending, to: :declined
    end

    # The owner takes an open invitation back.
    event :cancel do
      transitions from: :pending, to: :cancelled
    end

    # The owner removes a collaborator, or the collaborator leaves.
    event :remove do
      transitions from: :accepted, to: :removed
    end

    event :reinvite do
      transitions from: %i[declined cancelled removed], to: :pending
    end
  end

end
