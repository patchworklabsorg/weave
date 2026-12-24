# frozen_string_literal: true

# The feature flags that Weave checks, and the Flipper setup that goes with them.
# config/initializers/flipper.rb requires this file by hand, so Zeitwerk ignores
# it (see config/application.rb): an initializer cannot use a reloadable constant.
module FeatureFlags
  class UnknownFlag < StandardError; end

  # Every flag that the app checks, with a description for the Flipper UI. Add a
  # flag here before you call Flipper.enabled? for it. The initializer creates
  # each flag at boot, disabled, so the UI shows it before anyone turns it on.
  FLAGS = {
    digital_id_off: "Takes away the ID check with the outside provider (Didit), which every member has when the " \
                    "provider's keys are set. The member uses the upload and the call. Turn it on for one member, a " \
                    "group or everyone.",
    digital_id_open_without_credit: "Keeps the digital ID path open when the provider's credit is used up. Without it, Weave closes " \
                                    "the path and members use the upload. Turn it on for everyone, not for one member.",
    directory_field_scopes: "Limits each user in the directory API to the fields that the app's scopes allow (docs/OAUTH.md, " \
                            "\"Directory fields and scopes\"). First add the scopes that each app needs, or its checks fail. Turn it " \
                            "on for everyone, not for one member.",
    github_student_status: "Asks GitHub Education if a member is a verified student when they link or refresh GitHub. Without it, Weave " \
                           "does not ask, and the page mentions the status only if one is saved. Keep it off until GitHub stops " \
                           "answering 401 to our apps.",
    saml_idp: "Sign-in to other apps through SAML 2.0, and adding SAML apps on the admin pages (docs/SAML.md). Turn it on " \
              "for the admins group to test, and for everyone at launch.",
    session_revokers: "Lets Weave tell an app to end a member's session when the member loses access (docs/SESSION_REVOKERS.md). " \
                      "Only apps with a session revoker get calls. Turn it on for everyone, not for one member."
  }.freeze

  # The strict handler for Flipper. Flipper calls it when code checks a flag that
  # is not in the store yet. A flag that is not in FLAGS raises in development and
  # test, so a spec catches it, and only logs in production, so a typo does not
  # break a request.
  STRICT = ->(feature) { check_registered!(feature.key) }

  def self.registered?(key)
    FLAGS.key?(key.to_sym)
  end

  def self.check_registered!(key)
    return if registered?(key)

    message = "#{key.inspect} is not in FeatureFlags::FLAGS. Add it there first."
    raise UnknownFlag, message unless Rails.env.production?

    Rails.logger.warn("[flipper] #{message}")
  end

  # Creates every flag in FLAGS in the store. Flipper.add never changes a flag
  # that exists, so this is safe on every boot.
  def self.add_all
    FLAGS.each_key { |key| Flipper.add(key) }
  end
end

require_relative "feature_flags/user_lookup"
require_relative "feature_flags/groups"
require_relative "feature_flags/user_actor_adapter"
require_relative "feature_flags/actor_names"
