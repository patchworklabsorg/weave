# frozen_string_literal: true

require "rails_helper"
require "rake"

# The oauth tasks (lib/tasks/oauth.rake).
RSpec.describe "oauth rake tasks", type: :task do
  before(:all) do # rubocop:disable RSpec/BeforeAfterAll
    Rails.application.load_tasks unless Rake::Task.task_defined?("oauth:directory_fields")
  end

  def app(name, scopes) = Doorkeeper::Application.create!(name:, scopes:, redirect_uri: "https://app.example.com/cb")

  it "lists the fields that each directory app loses, with the flag on or off" do
    app("Other", "profile")
    app("Partial", "directory profile email slack groups roles verification age demographics guardian")
    app("Full", "directory basic_info slack groups roles verification residency age demographics guardian")

    %i[disable enable].each do |change|
      Flipper.public_send(change, :directory_field_scopes)
      Rake::Task["oauth:directory_fields"].reenable

      expect { Rake::Task["oauth:directory_fields"].invoke }
        .to output(/\AFull \(.*\): loses nothing\nPartial \(.*\): loses us_resident, us_residency_checked_on\n\z/).to_stdout
    end
  end
end
