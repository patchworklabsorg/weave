# frozen_string_literal: true

# == Schema Information
#
# Table name: user_sessions
# Database name: primary
#
#  id                       :bigint           not null, primary key
#  device_info              :string
#  expiration_at            :datetime         not null
#  expiry_notified_at       :datetime
#  fingerprint              :string
#  ip                       :string
#  last_seen_at             :datetime
#  last_step_up_action      :string
#  last_step_up_at          :datetime
#  latitude                 :float
#  longitude                :float
#  os_info                  :string
#  revoked_at               :datetime
#  second_factor_at         :datetime
#  session_token_bidx       :string
#  session_token_ciphertext :string
#  signed_out_at            :datetime
#  step_up_code_attempts    :integer          default(0), not null
#  step_up_code_digest      :string
#  step_up_code_sent_at     :datetime
#  string                   :string
#  timezone                 :string
#  created_at               :datetime         not null
#  updated_at               :datetime         not null
#  impersonated_by_id       :bigint
#  user_id                  :bigint           not null
#
# Indexes
#
#  index_user_sessions_on_expiration_at       (expiration_at)
#  index_user_sessions_on_impersonated_by_id  (impersonated_by_id)
#  index_user_sessions_on_user_id             (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (impersonated_by_id => users.id)
#  fk_rails_...  (user_id => users.id)
#
class User
  class Session < ApplicationRecord
    include EncodedIds::HashidIdentifiable
    include SessionStepUp
    set_public_id_prefix :usess

    # The ciphertext columns are still tracked.
    has_paper_trail skip: [:session_token, :step_up_code_digest, :step_up_code_sent_at, :step_up_code_attempts]
    has_encrypted :session_token
    blind_index :session_token

    belongs_to :user
    belongs_to :impersonated_by, class_name: "User", optional: true


    scope :impersonated, -> { where.not(impersonated_by_id: nil) }
    scope :not_impersonated, -> { where(impersonated_by_id: nil) }
    scope :expired, -> { where("expiration_at <= ?", Time.zone.now) }
    scope :not_expired, -> { where("expiration_at > ?", Time.zone.now) }
    scope :recently_expired_within, ->(date) { expired.where("expiration_at >= ?", date) }

    extend Geocoder::Model::ActiveRecord
    geocoded_by :ip do |session, results|
      if (result = results.first)
        # A private address gives a result with no coordinates.
        session.latitude, session.longitude = result.coordinates if result.coordinates.any?
        session.approximate_location = [result.city, result.state, result.country].compact_blank.uniq.join(", ")
      end
    end
    after_validation :geocode, if: ->(session){ session.ip.present? and session.ip_changed? }

    # Webhook events for services (docs/WEBHOOKS.md). A session ends when the
    # user signs out or the session is revoked (both set expiration_at to
    # now), or when it runs out of time. The first two send session.expired
    # at once. NotifyExpiredSessionsJob sends it for the third. Each session
    # sends it once: expiry_notified_at records that it was sent.
    after_create -> { WebhookDispatcher.emit("session.created", WebhookPayloads.session(self)) }
    before_update :note_expiry, if: :ended_by_this_save?
    after_update :emit_session_expired, if: :saved_change_to_expiry_notified_at?

    # The sessions that ran out of time and did not send session.expired.
    # Only the last day: older sessions ended before Weave sent the event.
    scope :expiry_not_notified, -> { where(expiry_notified_at: nil, expiration_at: 1.day.ago..Time.zone.now) }

    # A fingerprint seen within this time is a device the user knows.
    KNOWN_DEVICE_WINDOW = 6.months

    after_create_commit :email_new_device_sign_in, if: :new_device?

    # The place name of the IP address, for the new-device email. Only set
    # right after the lookup: the table keeps the coordinates, not the name.
    attr_accessor :approximate_location

    # True when the account must have two-factor sign-in and this session has
    # one factor. The only thing it may do is the setup (see
    # ApplicationController#authenticate_user!).
    def two_factor_setup_due? = second_factor_at.nil? && user.two_factor_required?

    # Location display helper
    def location_name
      if latitude.present? && longitude.present?
        "#{latitude.round(2)}, #{longitude.round(2)}"
      else
        "Unknown Location"
      end
    end

    # Map display data
    def map_data
      return nil unless latitude.present? && longitude.present?

      {
        latitude: latitude,
        longitude: longitude,
        tooltip: map_tooltip,
        color: session_color
      }
    end

    def impersonated?
      !impersonated_by.nil?
    end

    def touch_last_seen_at
      return if last_seen_at&.after? LAST_SEEN_AT_COOLDOWN.ago # prevent spamming writes

      update(last_seen_at: Time.zone.now)
    end

    def expired?
      expiration_at <= Time.zone.now
    end

    # Signed out, revoked or out of time.
    def ended? = expired? || signed_out_at?

    # The member ended this session from the sessions page, or the account was
    # locked. A session that already ended keeps the time it ended. When it is
    # the latest of its device, the device is not known any more (see
    # new_device?).
    def revoke!
      now = Time.current
      return update!(revoked_at: now) if ended?

      update!(revoked_at: now, signed_out_at: now, expiration_at: now)
    end

    # The member says that this ended session was not theirs. The email is about
    # the first sign-in of a device, so its later ended sessions go too: one that
    # stayed would keep the device known. An active one keeps its Revoke button.
    def disown!
      same_device = fingerprint.present? ? user.user_sessions.where(fingerprint:, revoked_at: nil).select(&:ended?) : []
      transaction { (same_device | [self]).each(&:revoke!) }
    end

    LAST_SEEN_AT_COOLDOWN = 5.minutes

    private

    # The first session of an account is the sign-up, not news. A session with
    # no fingerprint (the script was blocked) counts as a new device: if it did
    # not, leaving the field out would be a way to sign in without an email.
    # So does a device whose latest session the member revoked: the email
    # asks them to do that when the sign-in was not theirs.
    def new_device?
      # Lower ids only: of two sign-ins at the same moment, one always emails.
      earlier = user.user_sessions.where(id: ...id)
      return false if earlier.none?
      return true if fingerprint.blank?

      latest = earlier.where(fingerprint:).order(:created_at).last
      latest.nil? || latest.revoked_at? || (latest.last_seen_at || latest.created_at) < KNOWN_DEVICE_WINDOW.ago
    end

    def email_new_device_sign_in
      UserMailer.new_device_sign_in(self, approximate_location).deliver_later
    end

    def ended_by_this_save?
      expiry_notified_at.nil? && will_save_change_to_expiration_at? && expiration_at <= Time.zone.now
    end

    def note_expiry
      self.expiry_notified_at = Time.zone.now
    end

    def emit_session_expired
      WebhookDispatcher.emit("session.expired", WebhookPayloads.session(self))
    end

    def map_tooltip
      parts = []
      parts << "IP: #{ip}" if ip.present?
      parts << "Device: #{device_info}" if device_info.present?
      parts << "Created: #{TimeHelper.time_text(created_at)}"
      parts << "Status: #{ended? ? 'Expired' : 'Active'}"
      # Mapkick shows the tooltip as plain text. Keep it so: device_info can be
      # the raw User-Agent.
      parts.join(" · ")
    end

    def session_color
      if ended?
        "#6B7280" # Gray for expired sessions
      elsif impersonated?
        "#F59E0B" # Orange for impersonated sessions
      else
        "#10B981" # Green for active sessions
      end
    end

  end

end
