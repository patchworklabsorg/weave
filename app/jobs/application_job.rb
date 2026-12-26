# frozen_string_literal: true

class ApplicationJob < ActiveJob::Base
  include Bullet::ActiveJob if Rails.env.development?
  # The permanent log of privileged attributes names the job when a job
  # changes one (see PrivilegedChangeActor).
  around_perform { |job, block| PrivilegedChangeActor.with(label: "job #{job.class.name}", &block) }

  # Automatically retry jobs that encountered a deadlock
  retry_on ActiveRecord::Deadlocked

  # Most jobs are safe to ignore if the underlying records are no longer available
  # discard_on ActiveJob::DeserializationError

end
