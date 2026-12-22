# frozen_string_literal: true

# The owners of an OAuth app, and the names it sees for its groups (see
# AppOwner and AppGroupName). Included into Doorkeeper::Application by
# config/initializers/oauth_application_public_id.rb.
#
# `uses_group_claim_names` is all or nothing: the groups claim holds either
# slugs or names, never a mix. So it turns on only when every linked group has
# a name, and LinksGroupToApp refuses a link without one after that.
module OauthApplicationGroupNames
  extend ActiveSupport::Concern

  included do
    # Who changed what the app receives. The other settings have no history.
    # A code reload in development includes this again.
    has_paper_trail on: :update, only: [:uses_group_claim_names], skip: [:secret] unless respond_to?(:paper_trail_options)

    has_many :app_owners, foreign_key: :application_id, dependent: :destroy, inverse_of: :application
    has_many :owners, through: :app_owners, source: :user
    has_many :app_group_names, foreign_key: :application_id, dependent: :destroy, inverse_of: :application

    validate :every_linked_group_has_a_name, if: -> { uses_group_claim_names && will_save_change_to_uses_group_claim_names? }
  end

  # The linked groups that still need a name.
  def unnamed_groups = AppAccess.linked_groups(self).where.not(id: app_group_names.select(:group_id)).order(:name)

  private

  def every_linked_group_has_a_name
    names = unnamed_groups.pluck(:name)
    errors.add(:base, "Give each linked group a name first: #{names.to_sentence}") if names.any?
  end

end
