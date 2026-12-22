# frozen_string_literal: true

# One merge of a duplicate account (merged) into the account that stays
# (survivor). A superadmin asks for it, the owner of each account confirms it
# from a link sent to that account's email, and a superadmin completes it. See
# AccountMerges and docs/ACCOUNT_MERGES.md.
#
# A completed row is the audit record of the merge and the alias of the merged
# account (see User.for_weave_id). It goes when the survivor is deleted.
# == Schema Information
#
# Table name: account_merges
# Database name: primary
#
#  id                    :bigint           not null, primary key
#  completed_at          :datetime
#  expires_at            :datetime         not null
#  merged_confirmed_at   :datetime
#  reason                :text             not null
#  status                :string           default("pending"), not null
#  summary               :jsonb            not null
#  survivor_confirmed_at :datetime
#  created_at            :datetime         not null
#  updated_at            :datetime         not null
#  completed_by_id       :bigint
#  merged_p_id           :string           not null
#  merged_user_id        :bigint           not null
#  requested_by_id       :bigint
#  survivor_id           :bigint           not null
#
# Indexes
#
#  index_account_merges_on_completed_by_id  (completed_by_id)
#  index_account_merges_on_merged_user_id   (merged_user_id)
#  index_account_merges_on_requested_by_id  (requested_by_id)
#  index_account_merges_on_survivor_id      (survivor_id)
#  index_account_merges_one_alias           (merged_p_id) UNIQUE WHERE ((status)::text = 'completed'::text)
#  index_account_merges_one_pending         (merged_user_id) UNIQUE WHERE ((status)::text = 'pending'::text)
#
# Foreign Keys
#
#  fk_rails_...  (completed_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (requested_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (survivor_id => users.id) ON DELETE => cascade
#
class AccountMerge < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :merge

  STATUSES = %w[pending completed declined cancelled].freeze
  SIDES = %w[survivor merged].freeze
  LIFETIME = 7.days

  belongs_to :survivor, class_name: "User"
  belongs_to :merged_user, class_name: "User", optional: true
  belongs_to :requested_by, class_name: "User", optional: true
  belongs_to :completed_by, class_name: "User", optional: true

  enum :status, STATUSES.index_by(&:itself), default: "pending", validate: true

  # Not to be confused with `pending`, which includes an expired request.
  scope :live, -> { pending.where(expires_at: Time.current..) }

  normalizes :reason, with: ->(value) { value.strip }
  validates :reason, presence: true, length: { maximum: 2000 }

  before_validation :set_defaults, on: :create

  # The links in the emails. The token is not stored. A change of the
  # account's email ends the link, because it proves only the old address.
  SIDES.each do |side|
    generates_token_for(side.to_sym, expires_in: LIFETIME) { account(side)&.email }
  end

  # The accounts whose merged Weave IDs match an ILIKE pattern, for the search.
  def self.survivor_ids_matching(pattern) = completed.where("merged_p_id ILIKE ?", pattern).select(:survivor_id)

  # [merge, side] for the token of a link, or nil.
  def self.for_link_token(token)
    SIDES.each do |side|
      merge = find_by_token_for(side.to_sym, token)
      return [merge, side] if merge
    end
    nil
  end

  def account(side) = side.to_s == "survivor" ? survivor : merged_user

  def link_token(side) = generate_token_for(side.to_sym)

  def confirmed_at(side) = side.to_s == "survivor" ? survivor_confirmed_at : merged_confirmed_at

  def confirmed? = SIDES.all? { |side| confirmed_at(side).present? }

  def expired? = pending? && expires_at <= Time.current

  def open? = pending? && !expired?

  private

  def set_defaults
    self.merged_p_id ||= merged_user&.p_id
    self.expires_at ||= LIFETIME.from_now
  end

end
