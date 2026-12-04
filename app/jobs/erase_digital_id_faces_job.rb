# frozen_string_literal: true

# Deletes the face templates that the provider kept for one person, for the
# duplicate face check (see DigitalIdProvider). The reference is the member's
# Weave ID, or the public id of a guardian's consent. It runs when the
# account is deleted, and when a guardian's consent is revoked or purged.
# Safe to run again.
class EraseDigitalIdFacesJob < ApplicationJob
  queue_as :low

  retry_on DigitalIdProvider::Error, wait: :polynomially_longer, attempts: 8
  discard_on DigitalIdProvider::NotConfigured

  def perform(reference)
    DigitalIdProvider.fetch!.erase_faces(reference)
  end

end
