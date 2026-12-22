# frozen_string_literal: true

namespace :one_time do
  desc "Mark users with managers as contractors"
  task mark_managed_as_contractors: :environment do
    puts "Finding users with managers..."

    users_with_managers = User.where.not(manager_id: nil)
    count = users_with_managers.count

    puts "Found #{count} users with managers"
    puts "Marking them as contractors..."

    users_with_managers.find_each do |user|
      RoleGrants.grant!(user, "contractor", reason: "one_time:mark_managed_as_contractors")
    end

    puts "✅ Gave #{count} users the contractor role"

    # Show summary
    puts "\nSummary:"
    User.contractors.includes(:manager).find_each do |user|
      manager_name = user.manager&.full_name || "None"
      puts "  - #{user.full_name} (#{user.email}) → Manager: #{manager_name}"
    end
  end
end

namespace :one_time do
  # Until 2026-10-30, InviteToSlackJob held back members under 18 until a
  # guardian consented. The Slack no longer needs consent, but nothing runs the
  # job again for the members it held back. Lists them; DRY_RUN=0 invites them.
  desc "Send the Slack invite to members under 18 who waited for guardian consent"
  task invite_minors_held_for_consent: :environment do
    dry_run = ENV.fetch("DRY_RUN", "1") != "0"
    users = User.where.not(email_confirmed_at: nil).where(slack_invited_at: nil, slack_id: nil)
                .select { |user| user.minor? && !user.under_minimum_age? && user.slack_required? }

    users.each_with_index do |user, index|
      puts "#{user.p_id} #{user.full_name}"
      # Spaced out: Slack rate-limits its admin API for the whole workspace.
      InviteToSlackJob.set(wait: index * 2.seconds).perform_later(user.id) unless dry_run
    end
    puts dry_run ? "#{users.size} members. Run with DRY_RUN=0 to invite them." : "Queued #{users.size} invites."
  end

  # Guardians who consented before 2026-12-22 were never asked about the monthly
  # report (see GuardianContacts). Puts each one on file with no choice, so they
  # get no report. ASK=1 also emails them the question.
  desc "Put guardians who consented before the monthly report on file (ASK=1 emails them the question)"
  task add_guardian_contacts: :environment do
    dry_run = ENV.fetch("DRY_RUN", "1") != "0"
    ask = ENV["ASK"] == "1"
    consents = GuardianConsent.granted.where.not(user_id: nil).includes(:user).select { |consent| consent.user.minor? }
    added = consents.count { |consent| GuardianContacts.find(consent.user, consent.guardian_email).nil? }
    if dry_run
      puts "#{consents.size} guardians, #{added} not on file yet. Run with DRY_RUN=0 to add them, and ASK=1 to email the question."
      next
    end

    asked = 0
    consents.each do |consent|
      contact = GuardianContacts.from_consent(consent)
      asked += 1 if ask && contact&.reports_state == :unanswered && contact.reports_chosen_at.nil? && GuardianContacts.ask(contact)
    end
    puts "Added #{added} guardians. Asked #{asked} about the monthly report."
  end
end
