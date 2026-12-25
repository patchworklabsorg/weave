# frozen_string_literal: true

# Creates the test databases of a git worktree on the first test run in it (config/database.yml gives each worktree
# its own). Needs the environment, and goes before Rails checks the schema. Elsewhere, and with DATABASE_URL,
# a missing database is an error as before. The file lock is for two first runs at the same time.
if File.file?(Rails.root.join(".git")) && ENV["DATABASE_URL"].blank?
  FileUtils.mkdir_p(Rails.root.join("tmp"))
  File.open(Rails.root.join("tmp/create_test_databases.lock"), File::RDWR | File::CREAT) do |lock|
    lock.flock(File::LOCK_EX)
    ActiveRecord::Base.connection.verify!
  rescue ActiveRecord::NoDatabaseError
    warn "Creating the test databases of this checkout..."
    system({ "RAILS_ENV" => "test" }, Rails.root.join("bin/rails").to_s, "db:create", "db:schema:load",
           out: File::NULL, exception: true)
  end
end
