# frozen_string_literal: true

# Which scopes an OAuth app may have, from its trust level (see
# OauthApplicationTrust) and from who edits it. Every scope that is not in a
# list here is refused, so a new scope in config/initializers/doorkeeper.rb is
# closed to third-party apps until someone adds it.
module OauthAppScopes
  # The scopes a developer picks for their own app.
  DEVELOPER = %w[openid profile email].freeze

  # The most a third-party app may have. An admin can add the scopes that are
  # not in DEVELOPER. Never on a third-party app: `admin`, private member data
  # (phone, verification, residency, age, social, patches) and the app scopes
  # (directory, fulfillment, quilt, stash, introspect).
  THIRD_PARTY = (DEVELOPER + %w[slack groups roles]).freeze

  class << self
    # The scopes of the list that a third-party app may not have.
    def refused_for_third_party(scopes) = scopes.map(&:to_s) - THIRD_PARTY

    # What a developer's edit gives: they change only the DEVELOPER scopes.
    # A scope an admin added stays, and a forged one is dropped.
    def merge_developer_edit(submitted:, existing:)
      chosen = DEVELOPER & Array(submitted).map(&:to_s)
      chosen + (existing.map(&:to_s) - DEVELOPER)
    end

  end
end
