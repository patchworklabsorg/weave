# frozen_string_literal: true

require "rails_helper"

RSpec.describe SamlRequest do
  it "lives longer than a sign-in with a magic link and a second factor, under a handle that nobody can guess" do
    freeze_time do
      expect(create(:saml_request)).to have_attributes(expires_at: 35.minutes.from_now, handle: match(/\A\w{32}\z/))
    end
  end

  it "can be used once" do
    request = create(:saml_request)
    other_tab = described_class.find(request.id)

    expect(request.consume!).to be(true)
    expect(other_tab.consume!).to be(false)
  end

  it "can't be used after it expires" do
    request = create(:saml_request)

    travel_to(36.minutes.from_now) { expect(request.consume!).to be(false) }
  end
end
