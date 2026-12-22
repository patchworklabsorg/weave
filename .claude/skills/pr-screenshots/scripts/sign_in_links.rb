# frozen_string_literal: true

# Prints a one-time sign-in link for each email in EMAILS (comma-separated).
#
#   EMAILS=a@example.com,b@example.com DATABASE_URL=... RAILS_ENV=test \
#     bin/rails runner .claude/skills/pr-screenshots/scripts/sign_in_links.rb
#
# Each link works once. A failed sign-in uses it up, so print new links before
# each run.
#
# Admins and some roles must have two-factor sign-in. For them the line ends
# with a backup code: give it to the viewer as `code` in shoot.template.js.
# It replaces the authenticator app and the backup codes of that account, so it
# runs only in the test env.
abort "Run this with RAILS_ENV=test" unless Rails.env.test?

port = ENV.fetch("PORT", "3077")
ENV.fetch("EMAILS").split(",").map(&:strip).each do |email|
  user = User.find_by!(email:)
  if user.two_factor_required?
    (user.totp || user.build_totp).update!(verified_at: Time.current)
    code = User::BackupCode.generate_set!(user, active: true).first
  end
  link = User::MagicLink.issue!(user)
  puts ["#{email} http://127.0.0.1:#{port}/auth/magic_link/#{link.token}", code].compact.join(" ")
end
