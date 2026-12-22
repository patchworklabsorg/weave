# frozen_string_literal: true

# Preview at http://localhost:3000/rails/mailers/developer_app_mailer
class DeveloperAppMailerPreview < ActionMailer::Preview
  def invited
    application = Doorkeeper::Application.new(name: "Kite")
    DeveloperAppMailer.invited(DeveloperAppCollaborator.new(application:, email: "grace@example.org", invited_by: User.first))
  end

end
