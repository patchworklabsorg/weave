# frozen_string_literal: true

# The open values of the Knot and its program grants, from
# config/kyc/knot.yml (see docs/KYC.md).
module KnotSettings
  PATH = Rails.root.join("config/kyc/knot.yml")

  # grant_cap nil means no cap. The patch lead of a program is a role (see
  # KnotGrants.patch_lead?), not a value here.
  Program = Data.define(:key, :name, :grant_cap)

  class << self
    def config = @config ||= Rails.application.config_for(PATH)

    def programs
      config.fetch(:programs).to_h.map do |key, values|
        if values.key?(:patch_lead_p_ids)
          raise ArgumentError, "#{PATH}: programs.#{key}.patch_lead_p_ids is gone. A patch lead is a patch_lead role scoped to the program (see config/roles.yml)."
        end

        unless Patch::SLUG_FORMAT.match?(key.to_s)
          raise ArgumentError, "#{PATH}: programs.#{key}: a program key is a patch slug (lowercase letters, digits and single dashes)."
        end

        Program.new(key: key.to_s, name: values.fetch(:name), grant_cap: values[:grant_cap])
      end
    end

    def program(key) = programs.find { |program| program.key == key.to_s }

    def program_keys = programs.map(&:key)

    # Two-letter codes of the countries that issue one national identity
    # number for life (see VerificationIdentifiers#errors).
    def lifetime_national_id_countries = Array(config[:lifetime_national_id_countries]).map { |code| code.to_s.upcase }

    def lifetime_national_id_country?(code) = lifetime_national_id_countries.include?(code.to_s.upcase)

  end
end
