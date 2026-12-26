# frozen_string_literal: true

OkComputer::Registry.register "database", OkComputer::ActiveRecordCheck.new
OkComputer::Registry.register "migrations", OkComputer::ActiveRecordMigrationsCheck.new
OkComputer::Registry.register "cache", OkComputer::CacheCheckSolidCache.new
OkComputer::Registry.register "ruby_version", OkComputer::RubyVersionCheck.new

# Only require authentication if credentials are available (not during asset precompilation)
if Rails.application.credentials.okcomputer.present?
  OkComputer.require_authentication(Rails.application.credentials.okcomputer[:username], Rails.application.credentials.okcomputer[:password], except: %w(default nonsecret))
end

# Run checks in parallel
OkComputer.check_in_parallel = true

OkComputer.mount_at = false

# Log when health checks are run
OkComputer.logger = Rails.logger
