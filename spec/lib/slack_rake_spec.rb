# frozen_string_literal: true

require "rails_helper"
require "rake"

# The sync tasks (lib/tasks/slack.rake).
RSpec.describe "slack rake tasks", type: :task do
  before(:all) do # rubocop:disable RSpec/BeforeAfterAll
    Rails.application.load_tasks unless Rake::Task.task_defined?("slack:sync_to_idp")
  end

  %w[slack:sync_to_idp slack:sync_to_slack].each do |name|
    it "#{name} stops with a message when Slack is not configured" do
      allow(SlackService).to receive(:new).and_return(instance_double(SlackService, configured?: false,
                                                                                    sync_slack_users_to_idp: nil,
                                                                                    sync_idp_users_to_slack: nil))
      Rake::Task[name].reenable

      expect { Rake::Task[name].invoke }
        .to raise_error(SystemExit).and output(/Slack is not configured/).to_stderr.and output.to_stdout
    end
  end
end
