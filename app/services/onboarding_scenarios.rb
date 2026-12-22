# frozen_string_literal: true

# The registry of signup sources. Each one is a class (a subclass of
# OnboardingScenarios::Base) that says how its people join: the page at
# /join/:slug, the extra form fields, the Slack access and channels, and the
# welcome messages in Slack. See docs/ONBOARDING.md.
#
# users.signup_scenario keeps the slug. It is what the person claimed by
# opening that page, never a proof: a scenario gives no role and no app access.
module OnboardingScenarios
  # An explicit list, so it does not depend on which classes are loaded.
  def self.all = [Default, Staff, Contractor, Board]

  # The scenario class for a /join/:slug page, or nil.
  def self.find(slug)
    slug = slug.to_s.downcase
    all.find { |scenario| scenario.slug == slug } if slug.present?
  end

  # The scenario of a user. Slack-made and older accounts have none, and a
  # scenario can be removed later: both use the default.
  def self.for(user) = (find(user.signup_scenario) || Default).new(user)
end
