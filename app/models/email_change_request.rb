# frozen_string_literal: true

# A member's request to make another of their addresses the primary email.
#
# Magic links go to the primary email, so whoever controls it controls the
# account. A signed-in browser alone must not be able to change it:
#
#   member asks, after a step-up (start!) -> old address approves
#   (verify_old_email!) -> new address confirms (verify_new_email!) -> done
#
# Each address gets its own link, and the new address gets its link only after
# the old one approved. Either link can also cancel the request. A new request
# cancels the one before it.
# == Schema Information
#
# Table name: email_change_requests
# Database name: primary
#
#  id                         :bigint           not null, primary key
#  cancelled_at               :datetime
#  completed_at               :datetime
#  expires_at                 :datetime         not null
#  new_email_ciphertext       :text             not null
#  new_email_token_bidx       :string
#  new_email_token_ciphertext :text
#  new_email_verified_at      :datetime
#  old_email_ciphertext       :text             not null
#  old_email_token_bidx       :string           not null
#  old_email_token_ciphertext :text             not null
#  old_email_verified_at      :datetime
#  requested_from_ip          :string
#  created_at                 :datetime         not null
#  updated_at                 :datetime         not null
#  user_id                    :bigint           not null
#
# Indexes
#
#  index_email_change_requests_on_new_email_token_bidx  (new_email_token_bidx) UNIQUE
#  index_email_change_requests_on_old_email_token_bidx  (old_email_token_bidx) UNIQUE
#  index_email_change_requests_on_user_id               (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id)
#
class EmailChangeRequest < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :emc

  EXPIRATION = 24.hours
  TOKEN_BYTES = 32

  belongs_to :user

  has_encrypted :old_email, :new_email, :old_email_token, :new_email_token
  blind_index :old_email_token, :new_email_token

  validates :old_email, :new_email, :expires_at, presence: true

  scope :unfinished, -> { where(completed_at: nil, cancelled_at: nil) }
  scope :pending, -> { unfinished.where(expires_at: Time.current..) }

  class << self
    def start!(user, new_email:, requested_from_ip: nil)
      request = transaction do
        # Not user.lock!: that locks the account (see User#lock!).
        old_email = User.lock.find(user.id).email
        user.email_change_requests.unfinished.update_all(cancelled_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
        create!(user:, old_email:, new_email:, requested_from_ip:, old_email_token: new_token, expires_at: EXPIRATION.from_now)
      end
      EmailChangeMailer.approve(request).deliver_later
      request
    end

    def for_token(token)
      return nil if token.blank?

      find_by(old_email_token: token) || find_by(new_email_token: token)
    end

    def new_token = SecureRandom.urlsafe_base64(TOKEN_BYTES)

  end

  def completed? = completed_at.present?

  def cancelled? = cancelled_at.present?

  def expired? = expires_at <= Time.current

  def old_email_verified? = old_email_verified_at.present?

  # Also false when the account can't sign in, or when the primary email or
  # the new address changed since the request.
  def pending?
    cancellable? && user.can_authenticate? && user.email == old_email && new_email_address.present?
  end

  # Wider than pending?: while the account is locked nothing can be confirmed,
  # but a cancel must still hold after an unlock.
  def cancellable? = !completed? && !cancelled? && !expired?

  # Whether token is the link of the old address (and not of the new one).
  def old_email_token?(token)
    ActiveSupport::SecurityUtils.secure_compare(old_email_token, token.to_s)
  end

  # The step the holder of token can do now: :approve, :confirm or nil.
  def step_for(token)
    return nil unless pending?
    return :confirm unless old_email_token?(token)

    :approve unless old_email_verified?
  end

  # The old address approves. Returns false when there is nothing to approve.
  def verify_old_email!
    verified = serialize do
      next false if !pending? || old_email_verified?

      update!(old_email_verified_at: Time.current, new_email_token: self.class.new_token)
    end
    EmailChangeMailer.confirm(self).deliver_later if verified
    verified
  end

  # The new address confirms, which completes the change. Returns false when
  # there is nothing to confirm.
  def verify_new_email!
    completed = serialize do
      next false if !pending? || !old_email_verified?

      now = Time.current
      new_email_address.make_primary!
      # A sign-in link that went to the old address must not work any more.
      user.magic_links.live.update_all(expires_at: now) # rubocop:disable Rails/SkipsModelValidations
      update!(new_email_verified_at: now, completed_at: now)
    end
    EmailChangeMailer.changed(self).deliver_later if completed
    completed
  end

  def cancel!
    serialize { cancellable? && update!(cancelled_at: Time.current) }
  end

  private

  # The member's confirmed address that becomes primary. nil when they removed
  # it after the request.
  def new_email_address = user.email_addresses.confirmed.find_by(email: new_email)

  # One step at a time per member. start! takes the same row lock, so a new
  # request and a link of the old one cannot both win.
  def serialize
    transaction do
      User.where(id: user_id).lock.pick(:id)
      reload
      yield
    end
  end

end
