# frozen_string_literal: true

# The invitation to manage an app (see DeveloperAppInvitations). It holds no
# token: the invited person signs in to answer.
class DeveloperAppMailer < ApplicationMailer
  def invited(collaborator)
    @collaborator = collaborator
    @application = collaborator.application
    @inviter = collaborator.invited_by&.full_name || "A Weave member"
    @url = developer_apps_url(anchor: "invitations")

    mail(to: collaborator.email, subject: env_subject("#{@inviter} invites you to manage #{@application.name} on Weave"))
  end

end
