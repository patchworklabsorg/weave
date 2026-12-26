# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Blazer check emails" do # rubocop:disable RSpec/DescribeClass
  it "come from the Weave mail address" do
    expect(Blazer.from_email).to eq(Weave.mail_from)
  end
end
