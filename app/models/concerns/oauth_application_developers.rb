# frozen_string_literal: true

# The members who manage an OAuth app (see DeveloperApps), and its history.
# Included into Doorkeeper::Application by
# config/initializers/oauth_application_public_id.rb.
module OauthApplicationDevelopers
  extend ActiveSupport::Concern

  # What a version leaves out: the hash of the secret, the account id of the
  # owner (it would outlive the account), and the timestamps.
  UNVERSIONED = %i[secret owner_id created_at updated_at].freeze

  included do
    # nil for an app that an admin made.
    belongs_to :owner, class_name: "User", optional: true, inverse_of: :developer_apps
    # The database deletes them with the app.
    has_many :collaborators, class_name: "DeveloperAppCollaborator", dependent: nil, inverse_of: :application

    # This module is included again when the code reloads, and a second call
    # would record every change twice.
    has_paper_trail(skip: UNVERSIONED) unless respond_to?(:paper_trail_options)

    validates :name, length: { maximum: 100 }, format: { without: /[[:cntrl:]]/, message: "can't have line breaks" }, if: :third_party?
  end

  # The owner, or a collaborator who accepted.
  def developed_by?(user) = owned_by?(user) || (user.present? && collaborators.accepted.exists?(user_id: user.id))

  def owned_by?(user) = user.present? && owner_id == user.id

  # Records an event that changes no versioned column, for the activity log.
  def record_event!(name)
    self.paper_trail_event = name
    paper_trail.save_with_version
  ensure
    self.paper_trail_event = nil
  end
end
