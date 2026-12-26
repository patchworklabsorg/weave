# frozen_string_literal: true

require "rails_helper"

# The static error pages are served when the app itself is down, so they must
# not depend on the asset pipeline or on another host.
RSpec.describe "Static error pages" do # rubocop:disable RSpec/DescribeClass
  {
    "400.html"                     => "400",
    "404.html"                     => "404",
    "406-unsupported-browser.html" => "406",
    "422.html"                     => "422",
    "500.html"                     => "500",
    "503.html"                     => "503"
  }.each do |file, code|
    it "#{file} is branded and self-contained" do
      html = Rails.public_path.join(file).read

      expect(html).to include(%(<p class="code">#{code}</p>), "Weave · Patchwork Labs")
      expect(html).not_to match(/<%/)
      expect(html).not_to match(/(?:src|href)="https?:\/\//)
      expect(html).not_to match(/\/assets\//)
    end
  end
end
