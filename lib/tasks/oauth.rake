# frozen_string_literal: true

namespace :oauth do
  desc "List each app with the directory scope, and the directory API fields that it loses when the " \
       "directory_field_scopes flag is on (docs/OAUTH.md). Changes nothing."
  task directory_fields: :environment do
    apps = Doorkeeper::Application.order(:name).select { |app| app.scopes.exists?("directory") }
    puts "No app has the directory scope." if apps.empty?

    apps.each do |app|
      lost = DirectoryUserSerializer.fields_lost(app)
      puts "#{app.name} (#{app.scopes}): #{lost.any? ? "loses #{lost.join(', ')}" : 'loses nothing'}"
    end
  end
end
