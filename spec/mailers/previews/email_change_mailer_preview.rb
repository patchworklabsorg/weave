# frozen_string_literal: true

class EmailChangeMailerPreview < ActionMailer::Preview
  def approve = EmailChangeMailer.approve(EmailChangeRequest.last)

  def confirm = EmailChangeMailer.confirm(EmailChangeRequest.where.not(new_email_token_bidx: nil).last)

  def changed = EmailChangeMailer.changed(EmailChangeRequest.last)

end
