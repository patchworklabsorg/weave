# frozen_string_literal: true

require "rails_helper"

RSpec.describe "config/database.yml" do # rubocop:disable RSpec/DescribeClass
  # Reads the file as Rails does, with its own merge of the environment.
  def database_names(env, url, queue_url: nil)
    original = ENV.to_h.slice("DATABASE_URL", "QUEUE_DATABASE_URL")
    ENV["DATABASE_URL"] = url
    ENV["QUEUE_DATABASE_URL"] = queue_url
    yaml = ERB.new(Rails.root.join("config/database.yml").read).result
    ActiveRecord::DatabaseConfigurations.new(YAML.safe_load(yaml, aliases: true))
                                        .configs_for(env_name: env).to_h { |config| [config.name, config.database] }
  ensure
    %w[DATABASE_URL QUEUE_DATABASE_URL].each { |key| ENV[key] = original[key] }
  end

  # One shared database holds one schema checksum, so each test start would drop
  # it and load it again.
  %w[development test].each do |env|
    it "gives the queue its own database in #{env} when DATABASE_URL is set" do
      expect(database_names(env, "postgres://me:pw@localhost:5432/weave_x?sslmode=disable"))
        .to eq("primary" => "weave_x", "queue" => "weave_x_queue")
    end

    it "lets QUEUE_DATABASE_URL pick the queue database in #{env}" do
      expect(database_names(env, "postgres://localhost/weave_x", queue_url: "postgres://localhost/jobs"))
        .to eq("primary" => "weave_x", "queue" => "jobs")
    end

    it "uses the default names in #{env} without DATABASE_URL" do
      expect(database_names(env, nil))
        .to eq("primary" => "patchwork-idp_#{env}", "queue" => "patchwork-idp_#{env}_queue")
    end
  end

  it "does not change the database of a deployed app" do
    expect(database_names("production", "postgres://db/weave"))
      .to eq("primary" => "weave", "queue" => "weave")
  end

  it "runs Solid Queue on the queue database in the test environment" do
    expect(Rails.application.config.solid_queue.connects_to).to eq(database: { writing: :queue })
  end
end
