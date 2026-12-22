# frozen_string_literal: true

# The signup page a member came through (the slug of an OnboardingScenarios
# class, nil for the default) and the last step of the Slack welcome messages
# they got (see OnboardingDialogue).
class AddOnboardingScenarioToUsers < ActiveRecord::Migration[8.1]
  def change
    # Two nullable columns with no default: no table rewrite, no backfill.
    safety_assured do
      change_table :users, bulk: true do |t|
        t.string :signup_scenario
        t.string :onboarding_step
      end
    end
  end

end
