# frozen_string_literal: true

# Who may answer an invitation or end a collaboration (see
# DeveloperAppInvitations).
class DeveloperAppCollaboratorPolicy < ApplicationPolicy
  # Only a member who confirmed the invited address.
  def accept?
    user.present? && record.pending? && user.email_addresses.confirmed.exists?(email: record.email)
  end

  def decline? = accept?

  # The owner cancels or removes. A collaborator leaves.
  def destroy?
    return false if user.nil?

    leave? || DeveloperAppPolicy.new(user, record.application).manage_collaborators?
  end

  def leave? = user.present? && record.accepted? && record.user_id == user.id

end
