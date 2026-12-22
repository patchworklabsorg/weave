# frozen_string_literal: true

# The switch that shows /developer/apps to a member (see DeveloperApps). A
# member sets it themselves. It opens the pages and gives no other right: apps
# and collaborators stay as they are when it is off.
module DeveloperMode
  # Skips validation: an account from the Slack import can miss a field that
  # has nothing to do with this.
  def self.set!(user, enabled:)
    user.update_attribute(:developer_mode, enabled) # rubocop:disable Rails/SkipsModelValidations
  end
end
