# frozen_string_literal: true

# Resolves which user, if any, a browser session is signed in as.
#
# A cookie carrying session[:user_id] is not sufficient on its own: the
# matching user_sessions record must still exist, be neither signed out nor
# expired, and the authenticating account must be unlocked and active. This
# is what makes User#lock!, suspension, single-session revocation and "sign out
# of all sessions" actually terminate access (and stops a stolen cookie from
# being valid forever).
#
# This is the one place that decision is made. ApplicationController uses it,
# and so do the places that don't inherit from ApplicationController: Doorkeeper's
# resource_owner_authenticator and admin_authenticator
# (config/initializers/doorkeeper.rb) and AdminConstraint (lib/admin_constraint.rb).
# When those had their own, weaker checks, a locked or suspended user could still
# complete an OAuth sign-in to every client, and a signed-out admin cookie still
# opened the engines mounted under /admin.
class SessionAuthenticator
  def initialize(session)
    @session = session
  end

  # The signed-in user, or nil when the session isn't signed in or is no longer
  # valid. Callers that own the session should reset it on nil when
  # session[:user_id] was present (see ApplicationController#load_authenticated_user).
  def user
    return @user if defined?(@user)

    @user = find_user
  end

  # True when the session is valid, but may only set up two-factor sign-in
  # (see User::Session#two_factor_setup_due?).
  def two_factor_setup_due? = user.present? && @record.two_factor_setup_due?

  private

  def find_user
    return nil if @session[:user_id].blank?

    user = User.find_by(id: @session[:user_id])
    return nil if user.nil?

    # During impersonation the real, authenticating identity is the admin
    # (session[:admin_id]); their session record is the one that was created at
    # login and is what we must validate.
    # When that admin no longer exists, the session is not valid.
    authenticating_user =
      if @session[:admin_id].present?
        User.find_by(id: @session[:admin_id])
      else
        user
      end
    return nil if authenticating_user.nil?

    return nil unless authenticating_user.can_authenticate?
    return nil unless valid_session_record?(authenticating_user)

    user
  end

  # When the person behind this cookie last proved who they are: the sign-in,
  # or a later step-up. Nil during impersonation: the member proved nothing, so
  # no client may read the admin's sign-in as theirs.
  def authenticated_at
    return nil if @session[:admin_id].present?

    owner = User.find_by(id: @session[:user_id])
    session_record(owner)&.authenticated_at if owner
  end

  private

  def session_record(user)
    user.user_sessions.find_by(session_token: @session.id.to_s) if @session.id.present?
  end

  # A live user_sessions row must back the cookie: present, not signed out, not
  # past its expiration, and with a second factor when the user needs one.
  def valid_session_record?(user)
    @record = record = session_record(user)
    return false if record.nil?

    return false if record.signed_out_at.present? || record.expired?

    # A session from one factor ends when the account can do two.
    record.second_factor_at.present? || !user.needs_second_factor?
  end

end
