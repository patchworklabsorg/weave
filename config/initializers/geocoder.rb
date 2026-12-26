# frozen_string_literal: true

# The lookup sends the address of a person to ipinfo.io, so never in the clear.
Geocoder.configure(use_https: true)
