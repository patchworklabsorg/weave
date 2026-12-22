# frozen_string_literal: true

# A SAML service provider is an oauth_applications row with no redirect URI
# (see SamlServiceProvider). Doorkeeper still requires one on every other row
# (allow_blank_redirect_uri in config/initializers/doorkeeper.rb).
class AllowBlankRedirectUriForSaml < ActiveRecord::Migration[8.1]
  def change
    change_column_null :oauth_applications, :redirect_uri, true
  end

end
