# frozen_string_literal: true

require "rails_helper"

RSpec.describe UiHelper, type: :helper do
  describe "#external_link" do
    it "links an https URL" do
      expect(helper.external_link("Website", "https://example.com")).to include('href="https://example.com"')
    end

    ["javascript:alert(1)", "mailto:foo", "not a url", nil].each do |url|
      it "shows #{url.inspect} as text" do
        expect(helper.external_link("Website", url)).to start_with("<span").and include("Website")
      end
    end
  end
end
