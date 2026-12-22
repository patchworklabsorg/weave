# frozen_string_literal: true

module OnboardingScenarios
  # Shared by the people who work with Patchwork Labs: staff, contractors and
  # the board. The page gives no role. An admin still grants it (see
  # RoleGrants), and the first welcome message says so.
  class Team < Base
    def label = I18n.t("onboarding.scenarios.#{slug}.label")
    def headline = I18n.t("onboarding.scenarios.#{slug}.headline")
    def subtitle = I18n.t("onboarding.scenarios.#{slug}.subtitle")

    # They know how they found Patchwork. Contracts and payroll need the
    # legal name.
    def form_fields = %i[legal_name phone_number]

    def steps = [:team_role, *super]

  end
end
