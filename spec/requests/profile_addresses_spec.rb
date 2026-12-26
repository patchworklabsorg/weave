# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Profile addresses", type: :request do
  let(:user) { create(:user, :verified, first_name: "John", last_name: "Doe") }
  let(:address) { { line1: "1 Main St", city: "Boston", state: "MA", postal_code: "02101", country: "US" } }

  before { sign_in_via_magic_link(user) }

  # The fields that a browser posts: the rendered form, plus the changes. With
  # "same as shipping" on, address_sync_controller posts no billing fields.
  def submit_profile(changes = {}, same_as_shipping: false)
    get edit_profile_path
    form = Nokogiri::HTML(response.body).at_css("form[data-controller='address-sync']")
    fields = form.css("input[name], textarea[name]").reject { |field| field["type"] == "checkbox" && !field.key?("checked") }
    posted = Rack::Utils.parse_nested_query(fields.map { |field| "#{CGI.escape(field['name'])}=#{CGI.escape((field['value'] || field.text).to_s)}" }.join("&"))["user"]
    posted["billing_same_as_shipping"] = same_as_shipping ? "1" : "0"
    posted.delete("billing_address_attributes") if same_as_shipping

    patch update_profile_path, params: { user: posted.deep_merge(changes.deep_stringify_keys) }
  end

  it "saves the profile of a member with no address" do
    submit_profile({ first_name: "Jane" })

    expect(response).to redirect_to(root_path)
    expect(user.reload).to have_attributes(first_name: "Jane", shipping_address: nil, billing_address: nil)
  end

  it "saves a shipping address without a billing address" do
    submit_profile({ shipping_address_attributes: address })

    expect(response).to redirect_to(root_path)
    expect(user.reload.shipping_address.line1).to eq("1 Main St")
    expect(user.billing_address).to be_nil
  end

  it "copies the shipping address to billing when they are the same" do
    submit_profile({ shipping_address_attributes: address }, same_as_shipping: true)

    expect(response).to redirect_to(root_path)
    expect(user.reload.shipping_address.line1).to eq("1 Main St")
    expect(user.billing_address).to have_attributes(line1: "1 Main St", postal_code: "02101")
  end

  it "saves a contact from the name fields of the form" do
    contact = { contact_first_name: "Jane", contact_last_name: "Doe", contact_email: "jane@example.com" }

    submit_profile({ shipping_address_attributes: { **address, **contact, country: "us" } })

    expect(response).to redirect_to(root_path)
    expect(user.reload.shipping_address).to have_attributes(contact)
    expect(user.shipping_address[:country]).to eq("US")
  end

  it "asks for the country as a two-letter code" do
    submit_profile({ shipping_address_attributes: { **address, country: "USA" } })

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("must be a two-letter code")
  end

  context "with saved addresses" do
    before do
      create(:shipping_address, addressable: user, **address)
      create(:address, addressable: user, address_type: "billing", **address, line1: "2 Side St")
      user.reload
    end

    it "updates the saved billing address from the shipping address" do
      saved = user.billing_address

      submit_profile({ shipping_address_attributes: { line1: "3 New St" } }, same_as_shipping: true)

      expect(response).to redirect_to(root_path)
      expect(user.reload.billing_address).to eq(saved)
      expect(user.billing_address.line1).to eq("3 New St")
    end

    it "updates the saved shipping address when the form has no address id" do
      saved = user.shipping_address
      expect(ResidencyFlow).to receive(:address_changed!).with(user)

      patch update_profile_path, params: { user: { shipping_address_attributes: { **address, state: "TX" } } }

      expect(user.reload.shipping_address).to eq(saved)
    end

    it "keeps both addresses when the new one is not valid" do
      submit_profile({ shipping_address_attributes: { line1: "" } }, same_as_shipping: true)

      expect(response).to have_http_status(:unprocessable_content)
      expect(user.reload.shipping_address.line1).to eq("1 Main St")
      expect(user.billing_address.line1).to eq("2 Side St")
    end
  end
end
