# frozen_string_literal: true

# The command bar (needle) writes the app registry into every signed-in page, and that block names
# every Patchwork app: Weave, Krater, Quilt, Stash and Selvage. A spec that checks a page does *not*
# list something named after an app ("Krater" the OAuth app, "Stash" the patch) would read the bar's
# block and fail, though the page lists nothing of the sort. Those specs read the page without the bar.
module CommandBarHelpers
  def page_without_command_bar(body = response.body)
    body.sub(/<pw-command-bar\b.*?<\/pw-command-bar>/m, "")
  end
end

RSpec.configure do |config|
  config.include CommandBarHelpers, type: :request
end
