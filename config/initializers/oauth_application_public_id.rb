# frozen_string_literal: true

# Give OAuth applications a public id, like Service and the other models.
# Admin URLs use the hashid (/admin/oauth_applications/k5qx9z12) instead of the
# database id. This does not change the OAuth client_id (`uid`).
Rails.application.config.to_prepare do
  Doorkeeper::Application.include EncodedIds::HashidIdentifiable
  Doorkeeper::Application.include PublicParamLookup
  Doorkeeper::Application.set_public_id_prefix :app
  # The app launcher and access requests (see OauthApplicationLauncher).
  Doorkeeper::Application.include OauthApplicationLauncher
  # The patch the app belongs to (see OauthApplicationPatchLink).
  Doorkeeper::Application.include OauthApplicationPatchLink
  # The SAML side of an app that signs members in through SAML (see
  # OauthApplicationSaml).
  Doorkeeper::Application.include OauthApplicationSaml
  # Who made the app, and the scopes it may have (see OauthApplicationTrust).
  Doorkeeper::Application.include OauthApplicationTrust
  # How Weave ends the app's own sessions (see docs/SESSION_REVOKERS.md). The
  # database deletes it with the app.
  Doorkeeper::Application.has_one :revoker, class_name: "ApplicationRevoker", dependent: nil, inverse_of: :application
  # Pundit: Admin::OauthApplicationPolicy, not Admin::Doorkeeper::ApplicationPolicy.
  Doorkeeper::Application.define_singleton_method(:policy_class) { "OauthApplicationPolicy" }
  # The members who manage the app, and its history (see
  # OauthApplicationDevelopers).
  Doorkeeper::Application.include OauthApplicationDevelopers
  # Its owners, and its own names for groups (see OauthApplicationGroupNames).
  Doorkeeper::Application.include OauthApplicationGroupNames
end
