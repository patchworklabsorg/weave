# frozen_string_literal: true

# Merges a duplicate account into another one (see AccountMerges). Superadmin
# only: a merge moves access from one account to another and can't be undone.
class Admin::AccountMergesController < Admin::BaseController
  RECENT_LIMIT = 20

  before_action :set_merge, only: [:show, :complete, :cancel]
  before_action { authorize @merge || AccountMerge }

  def index
    @open = policy_scope(AccountMerge).live.includes(:survivor).order(:expires_at)
    @recent = policy_scope(AccountMerge).where.not(id: @open).includes(:survivor).order(updated_at: :desc).limit(RECENT_LIMIT)
  end

  def show
    @blockers = @merge.open? ? AccountMerges.blockers(@merge.survivor, @merge.merged_user) : []
  end

  def new
    @errors = []
  end

  def create
    survivor = find_person(params[:survivor])
    merged = find_person(params[:merged])
    @errors = []
    @errors << "No account matches the account to keep." if survivor.nil?
    @errors << "No account matches the account to merge into it." if merged.nil?
    return render(:new, status: :unprocessable_content) if @errors.any?

    result = AccountMerges.request(survivor:, merged:, reason: params[:reason], by: current_user)
    if result.success?
      redirect_to admin_account_merge_path(result.merge), notice: "The merge was requested. Each owner got an email to confirm it."
    else
      @errors = result.errors
      render :new, status: :unprocessable_content
    end
  end

  def complete
    result = AccountMerges.complete(@merge, by: current_user)
    if result.success?
      redirect_to admin_account_merge_path(@merge), notice: "The accounts were merged."
    else
      redirect_to admin_account_merge_path(@merge), alert: "Not merged: #{result.errors.join(' ')}"
    end
  end

  def cancel
    if AccountMerges.cancel!(@merge, by: current_user)
      redirect_to admin_account_merge_path(@merge), notice: "The merge was cancelled."
    else
      redirect_to admin_account_merge_path(@merge), alert: "This merge is already closed."
    end
  end

  private

  def refusal(_query) = [admin_root_path, "Only a superadmin can merge accounts."]

  def set_merge
    @merge = AccountMerge.find_by_public_param!(params[:id])
  end

  def find_person(value)
    value = value.to_s.strip
    User.find_by(p_id: value.upcase) || User.find_for_any_email(value)
  end

end
