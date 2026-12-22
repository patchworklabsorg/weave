# frozen_string_literal: true

require "rails_helper"

# == Schema Information
#
# Table name: saml_requests
# Database name: primary
#
#  id                       :bigint           not null, primary key
#  expires_at               :datetime         not null
#  force_authn              :boolean          default(FALSE), not null
#  handle                   :string           not null
#  is_passive               :boolean          default(FALSE), not null
#  relay_state              :string
#  created_at               :datetime         not null
#  request_id               :string           not null
#  saml_service_provider_id :bigint           not null
#
# Indexes
#
#  index_saml_requests_on_expires_at                (expires_at)
#  index_saml_requests_on_handle                    (handle) UNIQUE
#  index_saml_requests_on_saml_service_provider_id  (saml_service_provider_id)
#
# Foreign Keys
#
#  fk_rails_...  (saml_service_provider_id => saml_service_providers.id) ON DELETE => cascade
#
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
