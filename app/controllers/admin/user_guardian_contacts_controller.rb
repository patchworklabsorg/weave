# frozen_string_literal: true

# The parents and guardians of a member under 18, on the admin user page (see
# GuardianContacts). An admin adds one, corrects a name or an address, changes
# the choice about the monthly report, and removes one. A name or address on
# file shows, and changes, only while the glass is broken.
class Admin::UserGuardianContactsController < Admin::BaseController
  before_action :set_user
  before_action { authorize @user, :manage_guardian_contacts? }
  before_action :set_contact, except: :create

  def create
    return back(alert: "Only a member under 18 needs a parent or guardian on file.") unless @user.minor?

    result = GuardianContacts.add(@user, name: params[:name], email: params[:email], by: current_user)
    return back(alert: "Not added: #{result.errors.values.to_sentence}") unless result.success?

    back(notice: result.contact.asked_at ? "Added. We emailed them to ask about the monthly report." : "Added. We ask them about the monthly report when the member has guardian consent.")
  end

  def update
    unless @user == current_user || SensitiveDataAccess.open_for(admin: current_user, user: @user)
      return back(alert: "Your access to the sensitive details ended, so nothing was saved. Break the glass again.")
    end

    result = GuardianContacts.update(@contact, name: params[:name], email: params[:email])
    return back(alert: "Not saved: #{result.errors.values.to_sentence}") unless result.success?

    back(notice: result.contact.confirmed? ? "Saved." : "Saved. The new address must be confirmed before it gets a report.")
  end

  def reports
    on = params[:monthly_reports] == "1"
    if GuardianContacts.choose(@contact, reports: on, by: current_user)
      back(notice: on ? "They get the monthly report." : "They do not get the monthly report.")
    else
      back(alert: "They must open the link in our email first, so we know that the address is right.")
    end
  end

  def ask
    if GuardianContacts.ask(@contact)
      back(notice: "We emailed them to ask about the monthly report.")
    else
      back(alert: "Not sent. We asked a few minutes ago, or the member has no guardian consent.")
    end
  end

  def destroy
    @contact.destroy!
    back(notice: "Removed. The guardian consent itself did not change.")
  end

  private

  def set_user
    @user = User.find_by!(p_id: params[:user_id])
  end

  def set_contact
    @contact = GuardianContact.find_by_public_param!(params[:id])
    raise ActiveRecord::RecordNotFound unless @contact.user_id == @user.id
  end

  def back(**flash) = redirect_to(admin_user_path(@user, anchor: "parents"), **flash)

  def refusal(_query)
    return [admin_user_path(@user), "You can't change the parents on your own account."] if @user == current_user

    [admin_users_path, "You can only manage users below your own access level"]
  end

end
