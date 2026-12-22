# frozen_string_literal: true

# The page an account owner opens from the merge email (see AccountMerges). The
# link is the proof, so no sign-in is needed: the owner may no longer use one of
# the accounts. The GET changes nothing, so a mail scanner can't confirm.
class AccountMergeConfirmationsController < ApplicationController
  skip_before_action :authenticate_user!

  layout "sessions"

  before_action :set_merge

  def show
    render_state
  end

  def create
    confirmed = AccountMerges.confirm!(@merge, @side)
    flash[:alert] = "Weave could not confirm this account. Ask an admin to check its details." if !confirmed && @merge.open?
    redirect_to account_merge_confirmation_path(token: params[:token])
  end

  def destroy
    AccountMerges.decline!(@merge, @side)
    redirect_to account_merge_confirmation_path(token: params[:token])
  end

  private

  def set_merge
    @merge, @side = AccountMerge.for_link_token(params[:token])
    render_state(status: :not_found) if @merge.nil?
  end

  def render_state(status: :ok)
    @state = if @merge.nil? || @merge.expired? then :invalid
             elsif @merge.completed? then :completed
             elsif !@merge.pending? then :closed
             elsif @merge.confirmed_at(@side) then :confirmed
             else
               :form
             end
    render :show, status:
  end

end
