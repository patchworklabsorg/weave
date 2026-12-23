# frozen_string_literal: true

# Self-serve OAuth apps: a member turns on developer mode and makes their own
# apps on /developer/apps. No admin approves an app. The limits come from its
# trust level instead: every app here is third-party (OauthApplicationTrust),
# and a developer picks only the scopes in OauthAppScopes::DEVELOPER.
#
# The owner and the collaborators (DeveloperAppInvitations) manage an app. See
# DeveloperAppPolicy for who may do what. An app that a superadmin made
# internal can hold any scope, so only admins change it from then on.
module DeveloperApps
  MAX_APPS = 25

  class << self
    # Returns the app. Check #persisted? for errors. Its plaintext_secret is
    # readable on this object only.
    def create(owner:, attributes:)
      application = Doorkeeper::Application.new(owner:, trust_level: "third_party")
      assign(application, attributes)
      serialize_for(owner) do
        if owner.developer_apps.count >= MAX_APPS
          application.errors.add(:base, "You can have at most #{MAX_APPS} apps. Delete one first.")
        else
          application.save
        end
      end
      application
    end

    # The policy ran before the lock, so a superadmin can have made the app
    # internal since then.
    def update(application, attributes:)
      application.with_lock do
        unless application.third_party?
          application.errors.add(:base, "Weave admins manage this app now.")
          next false
        end

        assign(application, attributes)
        application.save
      end
    end

    # The old secret stops working at once. Read the new one from
    # application.plaintext_secret.
    def rotate_secret!(application)
      application.transaction do
        application.renew_secret
        application.save!
        application.record_event!("rotate_secret")
      end
    end

    # Returns the number of members who had a live token.
    def revoke_authorizations!(application)
      application.transaction do
        members = OauthAuthorizations.revoke_all!(application)
        application.record_event!("revoke_authorizations")
        members
      end
    end

    # Runs the block alone for this member, so two requests at once can't pass a
    # limit together. An advisory lock, because User#lock! locks the account.
    def serialize_for(user)
      Doorkeeper::Application.transaction do
        Doorkeeper::Application.connection.execute(
          Doorkeeper::Application.sanitize_sql_array(["SELECT pg_advisory_xact_lock(hashtext(?))", "developer_apps:#{user.id}"])
        )
        yield
      end
    end

    # Before an account is deleted: the collaborator who has been on an app the
    # longest, and can still sign in, becomes its owner. An app with nobody left
    # is deleted, so no app reads member data with nobody responsible for it.
    # An internal app stays with the admins.
    def release!(user)
      user.developer_apps.where.not(trust_level: "internal").find_each do |application|
        heir = application.collaborators.accepted.where.not(user_id: user.id)
                          .joins(:user).where(users: { status: "active", locked_at: nil }).order(:accepted_at, :id).first
        next delete_with_history!(application) if heir.nil?

        application.update_columns(owner_id: heir.user_id) # rubocop:disable Rails/SkipsModelValidations
        heir.destroy!
      end
      # An open invitation holds the address and no account id. In a merge, an
      # address that moved to the account that stays keeps its invitations.
      addresses = [user.email, *user.email_addresses.pluck(:email)] - (user.merged_into&.email_addresses&.pluck(:email) || [])
      DeveloperAppCollaborator.where(user_id: nil, email: addresses).find_each(&:destroy!)
    end

    private

    # The versions of the app hold its old names and redirect URIs, which can
    # name the person whose account goes.
    def delete_with_history!(application)
      items = { "DeveloperAppCollaborator" => application.collaborators.ids, application.class.polymorphic_name => [application.id] }
      application.destroy!
      items.each { |item_type, item_id| PaperTrail::Version.where(item_type:, item_id:).delete_all }
    end

    def assign(application, attributes)
      attributes = attributes.to_h.symbolize_keys
      existing = application.scopes.to_a
      application.assign_attributes(attributes.slice(:name, :redirect_uri, :confidential))
      application.scopes = OauthAppScopes.merge_developer_edit(submitted: attributes[:scopes], existing:).join(" ")
    end

  end
end
