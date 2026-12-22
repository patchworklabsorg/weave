# frozen_string_literal: true

# Links a group to an app together with the name the app sees for it (see
# AppGroupName). Raises ActiveRecord::RecordInvalid with the reason.
module AppGroupLinks
  module_function

  # `link` is a new ApplicationAccessGrant or ApplicationRoleAssignment. A group
  # that is linked already keeps its name: a new one would change the claim of
  # every member without a warning, so that is for .rename!.
  def link!(link, claim_name: nil)
    group = link.linked_group
    return link.save! if group.nil? || claim_name.blank?

    application = link.linked_application
    application.with_lock do
      name = application.app_group_names.find_or_initialize_by(group:)
      refuse!(name, "#{application.name} already calls #{group.name} \"#{name.claim_name}\"") if name.persisted? && name.claim_name != claim_name.strip
      name.update!(claim_name: claim_name.strip)
      link.save!
    end
  end

  # An empty name takes the name away, while the app still gets slugs.
  def rename!(application, group, claim_name)
    application.with_lock do
      name = application.app_group_names.find_or_initialize_by(group:)
      refuse!(name, "#{group.name} is not linked to #{application.name} anymore") unless AppAccess.linked_groups(application).exists?(id: group.id)
      next name.destroy! if claim_name.blank? && !application.uses_group_claim_names

      name.update!(claim_name: claim_name.to_s.strip)
    end
  end

  def refuse!(name, message)
    name.errors.add(:base, message)
    raise ActiveRecord::RecordInvalid, name
  end
end
