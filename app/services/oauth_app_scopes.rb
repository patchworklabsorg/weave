# frozen_string_literal: true

# Which scopes an OAuth app may have, from its trust level (see
# OauthApplicationTrust) and from who edits it. Every scope that is not in a
# list here is refused, so a new scope in lib/oauth_scope.rb is
# closed to third-party apps until someone adds it.
module OauthAppScopes
  # The scopes a developer picks for their own app.
  DEVELOPER = %w[openid profile email].freeze

  # The most a third-party app may have. An admin can add the scopes that are
  # not in DEVELOPER. Never on a third-party app: `admin`, private member data
  # (phone, verification, residency, age, social, patches) and the app scopes
  # (directory, fulfillment, quilt, stash, introspect).
  # `basic_info` is `profile` and `email` in one scope.
  THIRD_PARTY = (DEVELOPER + %w[basic_info slack groups roles]).freeze

  # Only a superadmin adds or removes these on an app. `introspect` lets an app
  # read the tokens of other apps.
  SUPERADMIN_ONLY = %w[introspect].freeze

  # Valid scopes that nobody can add or remove in a form, only from the
  # console. None yet.
  CONSOLE_ONLY = [].freeze

  class << self
    # Every scope that a form can add or remove.
    def assignable = Doorkeeper.config.scopes.to_a.map(&:to_s) - CONSOLE_ONLY

    # The scopes of an app after an edit by someone who may change only the
    # `allowed` scopes. Every other scope is locked: it stays if the app has
    # it, and a forged one is dropped.
    def merge_edit(submitted:, existing:, allowed:)
      (Array(submitted).map(&:to_s) & allowed) | (existing.map(&:to_s) - allowed)
    end

    # The scopes of the list that a third-party app may not have.
    def refused_for_third_party(scopes) = scopes.map(&:to_s) - THIRD_PARTY

    # What a developer's edit gives: they change only the DEVELOPER scopes.
    def merge_developer_edit(submitted:, existing:) = merge_edit(submitted:, existing:, allowed: DEVELOPER)

  end
end
