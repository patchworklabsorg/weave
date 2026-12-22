# frozen_string_literal: true

# Who made an OAuth app, which limits the scopes it may have (see
# OauthApplicationTrust). Every app that exists was made by an admin, so it is
# internal.
class AddTrustLevelToOauthApplications < ActiveRecord::Migration[8.1]
  def change
    add_column :oauth_applications, :trust_level, :string, null: false, default: "internal"
  end

end
