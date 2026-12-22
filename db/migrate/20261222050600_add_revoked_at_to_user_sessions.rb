# frozen_string_literal: true

# When the member ended the session from the sessions page. A sign-out only
# sets signed_out_at. A revoked device is not a known device any more (see
# User::Session#new_device?).
class AddRevokedAtToUserSessions < ActiveRecord::Migration[8.1]
  def change
    add_column :user_sessions, :revoked_at, :datetime
  end

end
