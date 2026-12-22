# frozen_string_literal: true

# The actions that need fresh proof of identity, not only a live session, and
# the methods that can give the proof (docs/STEP_UP.md).
#
# A new sensitive action goes in ACTIONS first, then its controller calls
# require_step_up (see StepUpAuthenticatable).
module StepUp
  # email_fallback: an emailed code is enough even when the member has a
  # passkey. It is false for each action that adds, removes or replaces a way
  # into the account: a person who can only read the member's email must not be
  # able to take away the passkey, or add their own and then do it. With
  # two-factor sign-in, an emailed code is never enough, as at sign-in.
  #
  # purpose completes "Confirm it's you to ...", on the page and in the email.
  Action = Data.define(:key, :purpose, :email_fallback, :return_to, :done)

  ACTIONS = [
    Action.new(key: "add_passkey", purpose: "add a passkey", email_fallback: false,
               return_to: "/profile/passkeys", done: "Thanks, we know it's you. You can now add a passkey."),
    Action.new(key: "remove_passkey", purpose: "remove a passkey", email_fallback: false,
               return_to: "/profile/passkeys", done: "Thanks, we know it's you. Choose Remove again to remove the passkey."),
    Action.new(key: "add_totp", purpose: "set up an authenticator app", email_fallback: false,
               return_to: "/profile/two_factor", done: "Thanks, we know it's you. You can now set up your app."),
    Action.new(key: "new_backup_codes", purpose: "make new backup codes", email_fallback: false,
               return_to: "/profile/two_factor", done: "Thanks, we know it's you. Choose Make new codes again."),
    Action.new(key: "email_change", purpose: "change your email addresses", email_fallback: false,
               return_to: "/profile/edit", done: "Thanks, we know it's you. You can now change your email addresses."),
    Action.new(key: "oidc_reauth", purpose: "continue signing in", email_fallback: true,
               return_to: "/", done: nil)
  ].index_by(&:key).freeze

  class << self
    def find(key) = ACTIONS[key.to_s]

    def fetch(key) = ACTIONS.fetch(key.to_s)

    # What the member can use for this action. :code is a code from the
    # authenticator app or a backup code. An admin with only a passkey has
    # backup codes too (User#needs_second_factor?). Never empty: a member with
    # no working passkey and no app has nothing stronger than email, so email
    # is allowed.
    def methods_for(user, action)
      passkey = user.passkeys.active.exists?
      two_factor = user.needs_second_factor?
      email = !two_factor && (action.email_fallback || !passkey)
      [(:passkey if passkey), (:code if two_factor), (:email if email)].compact
    end

  end
end
