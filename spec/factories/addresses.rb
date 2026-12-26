# frozen_string_literal: true

FactoryBot.define do
  factory :address, class: "UserAddress" do
    association :addressable, factory: :user
    line1 { "123 Main St" }
    line2 { nil }
    city { "Springfield" }
    state { "IL" }
    postal_code { "62701" }
    country { "US" }
    address_type { "shipping" }

    factory :shipping_address
  end
end
