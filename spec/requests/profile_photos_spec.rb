# frozen_string_literal: true

require "rails_helper"

# The initials picture is built from the member's name, so a character that
# means something in XML or in a template must come out as text.
RSpec.describe "Profile photos", type: :request do
  it "sends the photo and avatar paths to the initials" do
    user = create(:user)

    get user_profile_photo_path(user.p_id)
    expect(response).to redirect_to(user_initials_path(user.p_id))

    get user_avatar_path(user.p_id, "small")
    expect(response).to redirect_to(user_initials_path(user.p_id, "small"))
  end

  [["<", "%"], ["&", "'"]].each do |first, last|
    it "draws the initials #{first}#{last} as text" do
      user = create(:user, first_name: "#{first}x", last_name: "#{last}x")

      [user_initials_path(user.p_id), user_initials_circle_path(user.p_id, "small")].each do |path|
        get path

        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq("image/svg+xml")
        svg = Nokogiri::XML(response.body, &:strict)
        expect(svg.at_css("text").text).to eq("#{first}#{last}")
      end
    end
  end
end
