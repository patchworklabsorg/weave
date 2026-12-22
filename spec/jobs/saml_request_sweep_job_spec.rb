# frozen_string_literal: true

require "rails_helper"

RSpec.describe SamlRequestSweepJob, type: :job do
  it "deletes only the requests that expired" do
    create(:saml_request, expires_at: 1.minute.ago)
    live = create(:saml_request)

    described_class.perform_now

    expect(SamlRequest.all).to contain_exactly(live)
  end
end
