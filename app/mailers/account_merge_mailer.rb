# frozen_string_literal: true

# The emails of an account merge (see AccountMerges).
class AccountMergeMailer < ApplicationMailer
  helper AccountMergesHelper

  # The token is made here, so it is never a job argument.
  def confirm(merge, side)
    @user = merge.account(side)
    @url = account_merge_confirmation_url(token: merge.link_token(side))

    mail(to: @user.email, subject: env_subject("Confirm that both accounts are yours"))
  end

  # Goes to the primary address of each account. The one of the merged account
  # is now a secondary email of the account that stays.
  def completed(merge, side)
    @user = merge.survivor
    to = side == "merged" ? @user.email_addresses.find_by(id: merge.summary["merged_email_id"])&.email : @user.email
    return if to.nil?

    @merged_p_id = merge.merged_p_id
    @login_url = login_url

    mail(to:, subject: env_subject("Your accounts were merged"))
  end

end
