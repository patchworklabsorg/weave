# frozen_string_literal: true

module AccountMergesHelper
  MERGE_TONES = { "pending" => :info, "completed" => :success, "declined" => :danger, "cancelled" => :neutral }.freeze

  def merge_badge(merge)
    return badge("Expired", tone: :neutral) if merge.expired?

    badge(merge.status.humanize, tone: MERGE_TONES.fetch(merge.status))
  end

  # Who stopped a merge: the owner of one account, or an admin.
  def merge_closed_by(merge)
    case (closed_by = merge.summary["closed_by"])
    when nil then "It expired"
    when "survivor" then "The owner of the account to keep"
    when "merged" then "The owner of the duplicate account"
    else
      User.for_weave_id(closed_by)&.full_name || "A deleted user (#{closed_by})"
    end
  end

  # "ada@example.com" -> "a••@example.com". The owner of one account must not
  # learn the address of the other one if an admin picked the wrong person.
  def masked_email(email)
    name, domain = email.to_s.split("@", 2)
    "#{name.first}••@#{domain}"
  end
end
