# frozen_string_literal: true

# Preview all emails at http://localhost:3000/rails/mailers/step_up_mailer
class StepUpMailerPreview < ActionMailer::Preview
  # Preview this email at http://localhost:3000/rails/mailers/step_up_mailer/code
  def code
    StepUpMailer.code(User.first, "12345678", :add_passkey)
  end

end
