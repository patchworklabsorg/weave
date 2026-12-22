# frozen_string_literal: true

module Saml
  # The member attributes that Weave can send to a SAML service provider. A
  # superadmin selects the keys for each one (SamlServiceProvider#attribute_keys).
  #
  # Each value comes from the method that the OIDC claim uses, so both protocols
  # send the same value. Service providers store the names, so a name never
  # changes after launch.
  module Attributes
    Definition = Data.define(:name, :label, :value)

    CUSTOM = "urn:patchworklabs:weave:attribute:"

    ALL = {
      "email"       => Definition.new(name: "urn:oid:0.9.2342.19200300.100.1.3", label: "Email address",
                                      value: ->(user, application) { Attributes.email(user, application) }),
      "given_name"  => Definition.new(name: "urn:oid:2.5.4.42", label: "First name", value: ->(user, _) { user.first_name }),
      "family_name" => Definition.new(name: "urn:oid:2.5.4.4", label: "Last name", value: ->(user, _) { user.last_name }),
      "name"        => Definition.new(name: "urn:oid:2.16.840.1.113730.3.1.241", label: "Full name",
                                      value: ->(user, _) { user.full_name }),
      "weave_id"    => Definition.new(name: "#{CUSTOM}weave_id", label: "Weave ID", value: ->(user, _) { user.p_id }),
      "groups"      => Definition.new(name: "#{CUSTOM}groups", label: "Groups linked to this app",
                                      value: ->(user, application) { AppAccess.group_slugs(user, application) }),
      "roles"       => Definition.new(name: "#{CUSTOM}roles", label: "Roles in this app",
                                      value: ->(user, application) { AppAccess.role_keys(user, application) }),
      # A role key can hold ":", so "=" separates the patch from the role.
      "patches"     => Definition.new(name: "#{CUSTOM}patches", label: "Patch roles",
                                      value: lambda { |user, _|
                                        PatchRoles.for(user).flat_map { |slug, keys| keys.map { |key| "#{slug}=#{key}" } }
                                      })
    }.freeze

    # [[key, name, [value, ...]], ...] for the keys the app gets, without
    # blank values.
    def self.for(user, application)
      ALL.slice(*application.saml_service_provider.attribute_keys).filter_map do |key, definition|
        values = Array(definition.value.call(user, application)).compact_blank
        [key, definition.name, values] if values.any?
      end
    end

    # A service provider can link accounts by email, so an address that the
    # member did not confirm must never reach it. An address on the app's email
    # domains is always confirmed (see AppAccess.email_for).
    def self.email(user, application)
      return unless user.email_verified? || AppAccess.email_domain_required?(application)

      AppAccess.email_for(user, application)
    end

  end
end
