# frozen_string_literal: true

# /apps/:id/access: what an app owner may see and change. The record is the
# app. Owners change no other setting of the app: those stay in the admin
# panel.
class AppAccessPolicy < ApplicationPolicy
  def show? = user.present? && (user.superadmin? || record.app_owners.exists?(user_id: user.id))

  # Whether the app gets its own names for its groups.
  def update? = show?

end
