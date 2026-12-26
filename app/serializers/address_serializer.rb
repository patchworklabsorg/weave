# frozen_string_literal: true

class AddressSerializer
  def initialize(address)
    @address = address
  end

  def as_json
    {
      id: @address.public_id,
      address_type: @address.address_type,
      line1: @address.line1,
      line2: @address.line2,
      line3: @address.line3,
      city: @address.city,
      state: @address.state,
      postal_code: @address.postal_code,
      # The ISO 3166 code. Address#country gives a country object.
      country: @address[:country],
      latitude: @address.latitude,
      longitude: @address.longitude
    }
  end

end
