# frozen_string_literal: true

# The emails of a primary email change (see EmailChangeRequest). The link
# tokens are read from the record, so they are never job arguments.
class EmailChangeMailer < ApplicationMailer
  # To the old address: approve the change, or cancel it.
  def approve(request)
    set_request(request)
    @url = email_change_url(token: request.old_email_token)

    mail(to: request.old_email, subject: env_subject("Approve your email change"))
  end

  # To the new address, after the old one approved.
  def confirm(request)
    set_request(request)
    @url = email_change_url(token: request.new_email_token)

    mail(to: request.new_email, subject: env_subject("Confirm your new primary email"))
  end

  # To the old address, when the change is done.
  def changed(request)
    set_request(request)

    mail(to: request.old_email, subject: env_subject("Your primary email was changed"))
  end

  private

  # @user links the message history to the member, also when the address is not
  # their primary email. Account deletion finds the history by that link.
  def set_request(request)
    @request = request
    @user = request.user
  end

  def recipient_time_zone(_to) = @user.time_zone

end
