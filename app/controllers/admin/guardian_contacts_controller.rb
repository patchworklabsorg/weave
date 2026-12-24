# frozen_string_literal: true

# Members under 18 with a parent or guardian on file, and who gets the monthly
# report (see GuardianContact). The names and addresses are on the member's
# page, behind a break-glass.
class Admin::GuardianContactsController < Admin::BaseController
  keyboard_hint :list, only: :index

  Row = Data.define(:user, :contacts) do
    def reports = contacts.count { |contact| contact.reports_state == :on }

    def waiting = contacts.count { |contact| contact.reports_state == :unanswered }

    # No parent on file, or none who answered yet.
    def to_do? = contacts.none? { |contact| contact.reports_chosen_at.present? }
  end

  before_action { authorize GuardianContact }

  def index
    users = User.where(id: GuardianConsent.live.select(:user_id)).or(User.where(id: GuardianContact.select(:user_id)))
    users = users.where(id: User.search(params[:search]).select(:id)) if params[:search].present?
    # Birthdays are encrypted, so Ruby compares them.
    minors = users.includes(:guardian_contacts).select(&:minor?)
    @rows = minors.map { |user| Row.new(user:, contacts: user.guardian_contacts.to_a) }
                  .sort_by { |row| [row.to_do? ? 0 : 1, row.user.full_name.downcase] }
  end

end
