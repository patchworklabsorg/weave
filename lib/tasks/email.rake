# frozen_string_literal: true

namespace :email do
  desc "Send a test email with the delivery method of this environment"
  task :test, [:recipient] => :environment do |_t, args|
    recipient = args[:recipient] || "jasper@patchworklabs.org"

    puts "Sending test email to #{recipient}..."

    TestMailer.test_email(recipient).deliver_now
    puts "✅ Test email delivered with #{ActionMailer::Base.delivery_method}."
  end
end
