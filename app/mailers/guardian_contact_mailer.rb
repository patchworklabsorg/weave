# frozen_string_literal: true

# Asks a parent or guardian if they want the monthly report about a member
# under 18 (see GuardianContacts). Weave makes the signed link when it writes
# the email, so no job argument holds it.
class GuardianContactMailer < ApplicationMailer
  def ask(contact)
    @contact = contact
    # The history of this email belongs to the member (see VerificationMailer).
    @user = contact.user
    @choose_url = report_preference_url(token: ReportPreference.for_contact(contact).token)

    mail(to: contact.email, subject: env_subject(t("guardian_contact.mailer.ask_subject", first_name: @user.first_name)))
  end

end
