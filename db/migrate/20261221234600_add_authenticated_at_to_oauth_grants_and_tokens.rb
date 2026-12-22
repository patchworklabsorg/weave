# frozen_string_literal: true

# When the person behind an authorization proved who they are, in the session
# that gave it. It becomes the auth_time claim of the id_token.
class AddAuthenticatedAtToOauthGrantsAndTokens < ActiveRecord::Migration[8.1]
  def change
    add_column :oauth_access_grants, :authenticated_at, :datetime
    add_column :oauth_access_tokens, :authenticated_at, :datetime
  end

end
