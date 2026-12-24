# frozen_string_literal: true

# Be sure to restart your server when you modify this file.

# Define an application-wide content security policy.
# See the Securing Rails Applications Guide for more information:
# https://guides.rubyonrails.org/security.html#content-security-policy-header

Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self, :https
    policy.font_src    :self, :https, :data
    policy.img_src     :self, :https, :data, :blob
    policy.object_src  :none
    policy.script_src  :self, :https
    policy.style_src   :self, :https, :unsafe_inline
    # The command bar fetches each peer app's search from the browser. Those
    # are named exactly, from the same registry that is the CORS allowlist, so
    # the two cannot drift apart. :https alone would have worked in production
    # and silently blocked every peer in development, where the apps are
    # http://localhost on different ports.
    policy.connect_src :self, *CommandBar.peer_origins
    policy.frame_ancestors :none
    policy.base_uri :self
    policy.form_action :self

    # Specify URI for violation reports (optional - uncomment if you want to collect violations)
    # policy.report_uri "/csp-violation-report-endpoint"
  end

  # Generate a fresh random nonce per request for permitted inline scripts.
  # (Do NOT use the session id here: a nonce must be unpredictable and unique
  # per response, and the session id is neither.) Inline styles are permitted
  # via :unsafe_inline above so third-party mounted engines (letter_opener,
  # Flipper, Blazer, Mission Control) render correctly.
  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w(script-src)

  # Report violations without enforcing the policy (useful for testing)
  # Uncomment to test CSP without breaking functionality:
  # config.content_security_policy_report_only = true
end
