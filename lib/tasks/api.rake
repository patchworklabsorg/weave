# File: lib/tasks/api.rake
# This file provides a rake task to check the API health endpoint

namespace :api do
  desc "Test API health endpoint"
  task test_health: :environment do
    require 'net/http'

    puts "Testing API health endpoint..."

    begin
      uri = URI("http://localhost:3000/api/v1/health")
      response = Net::HTTP.get_response(uri)

      if response.code == "200"
        puts "✅ Health endpoint responded with 200 OK"
        puts "Response: #{response.body}"
      else
        puts "❌ Health endpoint returned status #{response.code}"
        puts "Response: #{response.body}"
      end
    rescue => e
      puts "❌ Failed to connect to health endpoint: #{e.message}"
    end
  end
end
