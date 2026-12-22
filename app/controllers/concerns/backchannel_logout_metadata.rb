# frozen_string_literal: true

# Adds Back-Channel Logout to the OpenID discovery document. The gem builds
# the document in a private method and has no setting for more fields.
# config/initializers/doorkeeper_openid_connect.rb prepends this to it.
module BackchannelLogoutMetadata
  private

  def provider_response
    super.merge(backchannel_logout_supported: AppSessionCheck.enabled?, backchannel_logout_session_supported: false)
  end
end
