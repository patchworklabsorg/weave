# frozen_string_literal: true

# If the site says that the account belongs to a verified student, and when it
# said so (see GithubStudentStatus). Both are empty when the site did not say.
class AddStudentToSocialProfiles < ActiveRecord::Migration[8.1]
  def change
    # Nullable columns without a default: PostgreSQL adds them without a rewrite.
    safety_assured do
      change_table :social_profiles, bulk: true do |t|
        t.boolean :student
        t.datetime :student_checked_at
      end
    end
  end

end
