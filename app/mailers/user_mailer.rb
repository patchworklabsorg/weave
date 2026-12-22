# frozen_string_literal: true

class UserMailer < ApplicationMailer
  def welcome_email(user)
    @user = user

    mail(
      to: @user.email,
      subject: env_subject("Welcome to Patchwork Labs")
    )
  end

  def email_address_confirmation(email_address)
    @email_address = email_address
    @user = email_address.user
    @confirmation_url = confirm_email_address_url(token: email_address.confirmation_token)

    mail(
      to: email_address.email,
      subject: env_subject("Confirm your email address")
    )
  end

  # Sent to the primary address when Slack adds a new address to the account,
  # so the user finds out if someone else changed their Slack profile.
  def slack_email_address_added(email_address)
    @email_address = email_address
    @user = email_address.user
    @profile_url = edit_profile_url

    mail(
      to: @user.email,
      subject: env_subject("A new email address was added to your account")
    )
  end

  # Asks a member who joined the Slack before the code-of-conduct flow to
  # accept it (see CodeOfConductRequestJob). Signing in sends them to /slack,
  # which shows the accept step.
  def code_of_conduct_request(user, deadline: nil, reason: :update)
    @user = user
    @paragraphs = CodeOfConductRequestJob.paragraphs(user, deadline:, reason:)
    @login_url = login_url
    @code_of_conduct_url = SlackService.code_of_conduct_url

    mail(
      to: @user.email,
      subject: env_subject(I18n.t("code_of_conduct_request.subject"))
    )
  end

  # Sent when a passkey is added, so the member finds out if someone else with
  # access to a signed-in browser added one.
  def passkey_added(passkey)
    @user = passkey.user
    @passkey_name = passkey.display_name
    @passkeys_url = passkeys_url

    mail(
      to: @user.email,
      subject: env_subject("A passkey was added to your account")
    )
  end

  # Takes the name, not the record: the passkey is deleted before this runs.
  def passkey_removed(user, passkey_name)
    @user = user
    @passkey_name = passkey_name
    @passkeys_url = passkeys_url

    mail(
      to: @user.email,
      subject: env_subject("A passkey was removed from your account")
    )
  end

  TWO_FACTOR_CHANGES = {
    "app_added"             => { subject: "Two-factor sign-in is on", text: "An authenticator app was added to your Patchwork Labs account. From now on, Weave asks for a code when you sign in without a passkey." },
    "app_removed"           => { subject: "Your authenticator app was removed", text: "The authenticator app was removed from your Patchwork Labs account. An email link signs in to your account without a code again, unless your role needs two-factor sign-in." },
    "backup_codes_replaced" => { subject: "Your backup codes were replaced", text: "New backup codes were made for your Patchwork Labs account. The old codes no longer work." },
    "backup_code_used"      => { subject: "A backup code was used", text: "One of the backup codes of your Patchwork Labs account was used. It can't be used again." },
    "reset"                 => { subject: "Your two-factor sign-in was reset", text: "An administrator removed the authenticator app, backup codes and passkeys from your Patchwork Labs account, and signed it out everywhere. Sign in with an email link." }
  }.freeze

  # Sent on every change to two-factor sign-in (see TwoFactor), so the member
  # finds out if someone else made it.
  def two_factor_changed(user, change)
    @user = user
    @change = TWO_FACTOR_CHANGES.fetch(change)
    @two_factor_url = two_factor_url

    mail(to: @user.email, subject: env_subject(@change[:subject]))
  end

  # Sent when a social profile is linked. Apps can read linked accounts (the
  # social scope), so the member finds out if someone else linked one. Takes
  # values, not the record: an unlink before the job runs must not drop the
  # email.
  def social_profile_linked(user, provider_name, username)
    @user = user
    @provider_name = provider_name
    @username = username
    @social_profiles_url = social_profiles_url

    mail(
      to: @user.email,
      subject: env_subject("A #{@provider_name} account was linked to your account")
    )
  end

  # Sent when a session starts on a device the account did not use lately (see
  # User::Session#new_device?).
  def new_device_sign_in(session, location)
    @user = session.user
    @device = device_text(session)
    @location = location.presence || "Unknown"
    # Not the zone of the new sign-in, which may be someone else's.
    @signed_in_at = Time.use_zone(@user.time_zone(except: session)) { TimeHelper.time_text(session.created_at) }
    @sessions_url = profile_sessions_url

    mail(
      to: @user.email,
      subject: env_subject("New sign-in to your account")
    )
  end

  private

  # The browsers the email names, as a session stores them: "<name> <major version>".
  RECOGNIZED_BROWSER = /\A(Chrome|Safari|Firefox|Microsoft Edge|Opera|Samsung Browser|DuckDuckGo|Yandex|Electron) \d{1,4}\z/

  # For a browser it does not know, a session stores the raw user agent. The
  # person who signs in writes that text, so it must not go into the email.
  def device_text(session)
    browser = session.device_info.to_s[RECOGNIZED_BROWSER] || "Unrecognized browser"
    [browser, session.os_info.presence].compact.join(" on ")
  end

end
