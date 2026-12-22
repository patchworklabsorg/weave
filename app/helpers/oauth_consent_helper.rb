# frozen_string_literal: true

module OauthConsentHelper
  # One value from OauthScope.consent, as text for the consent page.
  def consent_value(value)
    case value
    when true then "Yes"
    when false then "No"
    when nil, "" then "Not set"
    when Array then value.any? ? safe_join(value.map { |item| tag.span(item, class: "block") }) : "None"
    when Date, Time, ActiveSupport::TimeWithZone then time_label(value)
    else value
    end
  end
end
