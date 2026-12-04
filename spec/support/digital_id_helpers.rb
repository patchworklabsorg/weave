# frozen_string_literal: true

# A digital ID provider for specs (see DigitalIdProvider). Set state and
# reading to choose what the provider answers.
class FakeDigitalIdProvider < DigitalIdProvider::Base
  attr_accessor :state, :reading, :error, :balance
  attr_reader :deleted, :started, :kept_faces, :erased

  def initialize
    super
    @state = :pending
    @deleted = []
    @kept_faces = {}
    @erased = []
    @started = []
  end

  def key = "fake"

  def name = "Fake ID"

  def form_action_origins = ["https://id.example"]

  def start(verification, return_url:)
    raise error if error

    @started << { verification:, return_url: }
    DigitalIdProvider::Session.new(id: "sess-#{SecureRandom.hex(6)}", url: "https://id.example/session/open")
  end

  def check(_verification)
    raise error if error

    DigitalIdProvider::Check.new(state:, reading: (reading if state == :approved))
  end

  def delete(verification, keep_face_days: nil)
    raise error if error

    @deleted << verification.digital_id_session_id
    @kept_faces[verification.digital_id_session_id] = keep_face_days
    true
  end

  def erase_faces(reference)
    raise error if error

    @erased << reference
    true
  end

end

module DigitalIdHelpers
  # Turns the digital ID path on with a fake provider, for every member or
  # for the given ones. Returns the provider.
  def use_fake_digital_id_provider(*members)
    provider = FakeDigitalIdProvider.new
    DigitalIdProvider.current = provider
    members.any? ? members.each { |member| Flipper.enable_actor(DigitalIdProvider::FLAG, member) } : Flipper.enable(DigitalIdProvider::FLAG)
    provider
  end

  def digital_id_reading(**overrides)
    DigitalIdProvider::Reading.new(document_type: "passport", issuing_country: "DE", document_number: "C01X00T47", national_id: nil,
                                   legal_name: "Erika Mustermann", date_of_birth: Date.new(1990, 8, 12), issuing_region: nil,
                                   place_of_birth: "Berlin", **overrides)
  end
end

RSpec.configure do |config|
  config.include DigitalIdHelpers
  config.after { DigitalIdProvider.current = nil }
end
