# frozen_string_literal: true

require "rails_helper"

RSpec.describe "config/database.yml" do # rubocop:disable RSpec/DescribeClass
  def database_names(env, url)
    original = ENV["DATABASE_URL"]
    ENV["DATABASE_URL"] = url
    yaml = ERB.new(Rails.root.join("config/database.yml").read).result
    configs = YAML.safe_load(yaml, aliases: true).fetch(env)
    configs.to_h do |name, config|
      [name, ActiveRecord::DatabaseConfigurations::UrlConfig.new(env, name, config["url"], config.symbolize_keys).database]
    end
  ensure
    ENV["DATABASE_URL"] = original
  end

  # One shared database holds one schema checksum, so each test start would drop
  # it and load it again.
  %w[development test].each do |env|
    it "gives the queue its own database in #{env} when DATABASE_URL is set" do
      expect(database_names(env, "postgres://me:pw@localhost:5432/weave_x?sslmode=disable"))
        .to eq("primary" => "weave_x", "queue" => "weave_x_queue")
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
end
