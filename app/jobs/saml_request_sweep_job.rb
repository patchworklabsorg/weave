# frozen_string_literal: true

# Deletes SAML requests that nobody finished in time (see SamlRequest::KEEP).
class SamlRequestSweepJob < ApplicationJob
  queue_as :low

  def perform = SamlRequest.expired.in_batches.delete_all

end
