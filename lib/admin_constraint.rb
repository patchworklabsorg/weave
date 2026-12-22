# frozen_string_literal: true

# Guards the /admin namespace, including the engines mounted there (Blazer,
# Flipper, Mission Control, Audits1984) that have no authentication of their
# own. It runs before any controller does, so it validates the session through
# SessionAuthenticator rather than trusting session[:user_id]: otherwise a
# signed-out or expired admin cookie, or a suspended admin, still gets in.
#
# Admin::PagePolicy says who gets in: AdminConstraint.new(:blazer?) asks
# another of its rules than the default.
#
# An admin who signed in with one factor does not get in either. With
# setup_due: true it matches only those admins, for the route that sends them
# to the setup.
class AdminConstraint
  def initialize(query = :engine?, setup_due: false)
    @query = query
    @setup_due = setup_due
  end

  def matches?(request)
    authenticator = SessionAuthenticator.new(request.session)
    return false unless authenticator.user
    return false unless Admin::PagePolicy.new(authenticator.user, :page).public_send(@query)

    authenticator.two_factor_setup_due? == @setup_due
  end

end
