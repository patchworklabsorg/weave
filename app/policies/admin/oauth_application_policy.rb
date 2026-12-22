# frozen_string_literal: true

# OAuth apps in the admin panel. Any admin may look at apps, register one and
# edit its basic fields. Everything that decides who can sign in to an app, or
# what the app can read about other apps, is for a superadmin.
class Admin::OauthApplicationPolicy < Admin::BasePolicy
  def index? = admin?

  def show? = admin?

  def create? = admin?

  def update? = admin?

  # Deleting an app revokes every token it has.
  def destroy? = owner?

  # The response holds a working client secret, which lets its holder act as
  # the app (an `introspect` app included).
  def regenerate_secret? = superadmin?

  # A SAML app gets signed member data at the URL it is set up with. The flag
  # covers new apps only: a superadmin can always see and stop one that exists.
  def create_saml? = update_saml? && Flipper.enabled?(:saml_idp, user)

  def update_saml? = superadmin?

  # Who can sign in to the app: the access policy and its requirements, the
  # grants, and the group that takes access requests.
  def manage_access? = superadmin?

  def access_policy? = manage_access?

  def code_of_conduct? = manage_access?

  def guardian_consent? = manage_access?

  def email_domains? = manage_access?

  def verification? = manage_access?

  def access_request_group? = manage_access?

  # An owner decides which groups the app sees (see AppOwner).
  def manage_owners? = superadmin?

  # The session revoker: a call sends member data out of Weave.
  def manage_revoker? = superadmin?

  # A role is sent to the app and gives access to it.
  def manage_roles? = superadmin?

  # Introspection names the patch, and a resource server such as Quilt may
  # trust it to tell which patch calls.
  def link_patch? = superadmin?

  # Whether the app is an internal or a third-party one (see OauthAppScopes).
  def trust_level? = superadmin?

  # The scopes that this person may add to or remove from an app. Some are for
  # a superadmin (see OauthScope#superadmin?). The trust level of the app
  # limits the result too, for everyone (see OauthApplicationTrust).
  def allowed_scopes
    return [] unless admin?
    return OauthAppScopes.assignable if superadmin?

    OauthAppScopes.assignable - OauthScope.superadmin_scopes.map { |scope| scope.name.to_s }
  end

end
