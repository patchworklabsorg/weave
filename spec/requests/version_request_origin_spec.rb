# frozen_string_literal: true

require "rails_helper"

# Each PaperTrail version from a request holds its IP and user agent (see
# ApplicationController#info_for_paper_trail).
RSpec.describe "PaperTrail request origin", type: :request do
  let(:member) { create(:user, :verified, :accepted_code_of_conduct) }
  let(:headers) { { "REMOTE_ADDR" => "203.0.113.7", "User-Agent" => "Test browser #{'x' * 300}" } }

  def last_version = PaperTrail::Version.where(item_type: "User", item_id: member.id).order(:id).last

  it "stamps the IP and the user agent of the person who made the change" do
    sign_in_via_magic_link(member)
    patch update_profile_path, params: { user: { first_name: "Grace" } }, headers: headers

    expect(last_version).to have_attributes(whodunnit: member.id.to_s, ip: "203.0.113.7", impersonation_id: nil)
    expect(last_version.user_agent).to start_with("Test browser").and have_attributes(length: 255)
  end

  it "records both people for a change made while impersonating" do
    owner = create(:user, :owner, :verified)
    sign_in_via_magic_link(owner)
    post impersonate_admin_user_path(member)
    patch update_profile_path, params: { user: { first_name: "Grace" } }, headers: headers

    expect(last_version).to have_attributes(whodunnit: owner.id.to_s, ip: "203.0.113.7")
    expect(Impersonation.find(last_version.impersonation_id)).to have_attributes(admin: owner, user: member)
  end

  it "leaves both empty outside a request" do
    member.update!(first_name: "Grace")

    expect(last_version).to have_attributes(ip: nil, user_agent: nil)
  end
end
