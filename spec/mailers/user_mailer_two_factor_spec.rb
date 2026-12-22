# frozen_string_literal: true

require "rails_helper"

RSpec.describe UserMailer do
  it "has a subject, a text and the link for every change" do
    user = create(:user, :verified)

    UserMailer::TWO_FACTOR_CHANGES.each do |change, copy|
      mail = described_class.two_factor_changed(user, change)

      expect(mail.to).to eq([user.email])
      expect(mail.subject).to include(copy[:subject])
      expect(mail.text_part.body.to_s).to include("/profile/two_factor")
      expect(mail.html_part.body.to_s).to include(copy[:text])
    end
  end
end
