# frozen_string_literal: true

# == Schema Information
#
# Table name: ahoy_visits
# Database name: primary
#
#  id               :bigint           not null, primary key
#  app_version      :string
#  browser          :string
#  city             :string
#  country          :string
#  device_type      :string
#  ip               :string
#  landing_page     :text
#  latitude         :float
#  longitude        :float
#  os               :string
#  os_version       :string
#  platform         :string
#  referrer         :text
#  referring_domain :string
#  region           :string
#  started_at       :datetime
#  user_agent       :text
#  utm_campaign     :string
#  utm_content      :string
#  utm_medium       :string
#  utm_source       :string
#  utm_term         :string
#  visit_token      :string
#  visitor_token    :string
#  user_id          :bigint
#
# Indexes
#
#  index_ahoy_visits_on_user_id                       (user_id)
#  index_ahoy_visits_on_visit_token                   (visit_token) UNIQUE
#  index_ahoy_visits_on_visitor_token_and_started_at  (visitor_token,started_at)
#
class Ahoy::Visit < ApplicationRecord
  self.table_name = "ahoy_visits"

  has_many :events, class_name: "Ahoy::Event", dependent: :destroy
  belongs_to :user, optional: true

  UTM_PARAMS = %w[utm_source utm_medium utm_campaign utm_content utm_term].freeze

  # What brought the person here: the UTM values of the link, or the app that
  # sent them to sign in. nil when the visit tells neither.
  def origin
    utm = slice(*UTM_PARAMS).compact_blank
    return utm.map { |name, value| "#{name.delete_prefix("utm_")}: #{value.truncate(100)}" }.join(", ") if utm.any?

    "app: #{oauth_application.name}" if oauth_application
  end

  private

  # The app whose authorize request started this visit. Its client_id is in
  # the landing page, so our apps need no UTM values on their sign-in links.
  def oauth_application
    return @oauth_application if defined?(@oauth_application)

    uri = URI.parse(landing_page.to_s)
    uid = Rack::Utils.parse_query(uri.query)["client_id"] if uri.path == "/oauth/authorize"
    @oauth_application = (Doorkeeper::Application.find_by(uid:) if well_formed_uid?(uid))
  rescue URI::InvalidURIError
    @oauth_application = nil
  end

  # Anyone can put anything in the landing page. The database raises an error
  # on a null byte or invalid UTF-8.
  def well_formed_uid?(uid) = uid.is_a?(String) && uid.valid_encoding? && uid.match?(/\A[\w-]+\z/)

end
