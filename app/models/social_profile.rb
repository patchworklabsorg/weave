# frozen_string_literal: true

# == Schema Information
#
# Table name: social_profiles
# Database name: primary
#
#  id                 :bigint           not null, primary key
#  provider           :string           not null
#  student            :boolean
#  student_checked_at :datetime
#  uid                :string           not null
#  username           :string           not null
#  created_at         :datetime         not null
#  updated_at         :datetime         not null
#  user_id            :bigint           not null
#
# Indexes
#
#  index_social_profiles_on_provider_and_uid      (provider,uid) UNIQUE
#  index_social_profiles_on_user_id_and_provider  (user_id,provider) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id)
#
# An account on another site (GitHub for now) that a member linked to Weave.
#
# A member links one by signing in to the site through OmniAuth (see
# SocialProfilesController), so the link proves that the account is theirs.
# Weave keeps only the site's account id, the public handle and, for GitHub,
# the student status. The access token from the sign-in is not stored: Weave
# never acts on the account.
#
# student is true or false as GitHub Education said at student_checked_at, and
# nil when it did not say (see GithubStudentStatus). Only a new sign-in
# ("Refresh") checks it again.
#
# The uid is the site's stable account id. The handle can change on the site,
# so linking the same account again ("Refresh") updates it. An account can be linked to
# one member only, and each member can link one account of each site.
#
# Unlinking deletes the row, so the account can be linked again (by anyone).
# The PaperTrail version keeps the record of it.
class SocialProfile < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :social

  # Each provider is an OmniAuth strategy name, with how to show the account.
  # authorize_origin is where OmniAuth sends the member to sign in.
  PROVIDERS = {
    "github" => { name: "GitHub", icon: :github, profile_url: "https://github.com/%s", authorize_origin: "https://github.com" }
  }.freeze

  # The history does not need the student status, and it outlives an unlink.
  has_paper_trail skip: [:student, :student_checked_at]

  belongs_to :user

  validates :provider, inclusion: { in: PROVIDERS.keys }
  validates :uid, presence: true, uniqueness: { scope: :provider }
  validates :username, presence: true
  validates :provider, uniqueness: { scope: :user_id }

  # Providers with an OAuth client (see config/initializers/omniauth.rb). A
  # provider without one is not offered.
  def self.configured_providers
    PROVIDERS.keys & Rails.application.config.x.social_providers
  end

  def self.authorize_origins = configured_providers.map { |provider| PROVIDERS.fetch(provider)[:authorize_origin] }

  def self.provider_name(provider) = PROVIDERS.fetch(provider)[:name]

  def self.icon(provider) = PROVIDERS.fetch(provider)[:icon]

  # Sets who the account is, from a sign-in on the site. A student status of nil
  # (unknown) keeps the last known answer, but never the one of another account.
  def assign_account(uid:, username:, student: nil)
    assign_attributes(uid:, username:)
    if !student.nil?
      assign_attributes(student:, student_checked_at: Time.current)
    elsif uid_changed?
      assign_attributes(student: nil, student_checked_at: nil)
    end
  end

  def provider_name = self.class.provider_name(provider)

  def icon = self.class.icon(provider)

  def profile_url = format(PROVIDERS.fetch(provider)[:profile_url], ERB::Util.url_encode(username))

end
