# frozen_string_literal: true

require "rails_helper"

# The queue is a different database, so a rollback can't take a job back.
# Rails ignores config.active_job.enqueue_after_transaction_commit without a
# warning, so config/application.rb sets it on ActiveJob::Base.
RSpec.describe "Enqueue after commit" do # rubocop:disable RSpec/DescribeClass
  include ActiveJob::TestHelper

  let(:message) { UserMailer.two_factor_changed(create(:user), "app_added") }

  it "is on for each job, also for the mail job, which is not an ApplicationJob" do
    expect([ApplicationJob, ActionMailer::MailDeliveryJob]).to all(have_attributes(enqueue_after_transaction_commit: true))
  end

  it "holds a job and an email until the transaction commits" do
    message
    clear_enqueued_jobs

    ApplicationRecord.transaction do
      HeartbeatJob.perform_later("default")
      message.deliver_later
      expect(enqueued_jobs).to be_empty
    end

    expect(enqueued_jobs.pluck("job_class")).to eq(%w[HeartbeatJob ActionMailer::MailDeliveryJob])
  end

  it "drops a job and an email when the transaction rolls back" do
    message
    clear_enqueued_jobs

    ApplicationRecord.transaction do
      HeartbeatJob.perform_later("default")
      message.deliver_later
      raise ActiveRecord::Rollback
    end

    expect(enqueued_jobs).to be_empty
  end
end
