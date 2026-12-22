# frozen_string_literal: true

# How Weave tells one OAuth app to end a member's session (see
# docs/SESSION_REVOKERS.md). The adapter builds the request, and CallRevokerJob
# sends it.
#
# Weave makes the signing secret of a webhook. A new URL gets a new secret, so the old
# receiver can't check or forge a call to the new one. The admin page shows a
# secret once, right after Weave makes it. Back-Channel Logout has no secret:
# the app checks the token with Weave's public keys.
# == Schema Information
#
# Table name: application_revokers
# Database name: primary
#
#  id                :bigint           not null, primary key
#  adapter           :string           not null
#  secret_ciphertext :text
#  url               :string           not null
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  application_id    :bigint           not null
#
# Indexes
#
#  index_application_revokers_on_application_id  (application_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (application_id => oauth_applications.id) ON DELETE => cascade
#
class ApplicationRevoker < ApplicationRecord
  ADAPTERS = { "backchannel_logout" => Revokers::BackchannelLogout, "webhook" => Revokers::Webhook }.freeze

  belongs_to :application, class_name: "Doorkeeper::Application", inverse_of: :revoker
  # The database deletes the calls with the revoker.
  has_many :calls, class_name: "RevokerCall", dependent: nil, inverse_of: :revoker

  has_encrypted :secret
  has_paper_trail skip: [:secret_ciphertext]

  normalizes :url, with: ->(url) { url.strip }

  validates :application_id, uniqueness: true
  validates :adapter, inclusion: { in: ADAPTERS.keys }
  validates :url, presence: true, length: { maximum: 2000 }
  validate :url_can_be_called, if: -> { url.present? }

  before_save :make_secret, if: -> { url_changed? || adapter_changed? }

  # The last call that reached the app, or tried to.
  def last_call = calls.where.not(last_attempt_at: nil).order(last_attempt_at: :desc).first

  def builder = ADAPTERS.fetch(adapter)

  def webhook? = adapter == "webhook"

  def rotate_secret!
    validate!
    make_secret
    # A plain save writes no version, because the secret is skipped. The
    # history must still show who rotated it, and when.
    paper_trail.save_with_version
  end

  private

  def make_secret
    self.secret = webhook? ? SecureRandom.hex(32) : nil
  end

  # WebhookUrlGuard checks the address again at each call.
  def url_can_be_called
    uri = URI.parse(url)
    schemes = WebhookUrlGuard.https_only? ? %w[https] : %w[https http]
    return errors.add(:url, "must be an #{schemes.first} address") unless schemes.include?(uri.scheme) && uri.host.present?

    errors.add(:url, "must not have a user name, a password or a #fragment") if uri.userinfo || uri.fragment
  rescue URI::InvalidURIError
    errors.add(:url, "is not valid")
  end

end
