# frozen_string_literal: true

# The invitation lifecycle of a collaborator (see DeveloperAppCollaborator):
#
#   pending -> accepted -> removed
#   pending -> declined | cancelled
#   declined | cancelled | removed -> pending (invited again)
#
# The email holds no token. The invited person signs in and answers on
# /developer/apps, where Weave shows the invitations to their confirmed
# addresses. A forwarded email gives nobody access.
module DeveloperAppInvitations
  Error = Class.new(StandardError)

  MAX_COLLABORATORS = 20
  # Each invitation sends an email to an address the owner typed.
  MAX_PER_DAY = 30
  REINVITE_AFTER = 1.hour

  class << self
    def invite!(application, email:, by:)
      collaborator = application.collaborators.build(email: email.to_s.strip.downcase, invited_by: by, invited_at: Time.current)
      raise Error, "You own this app already." if by.email_addresses.exists?(email: collaborator.email)

      # The versions name the sender: check_limits! counts them.
      PaperTrail.request(whodunnit: by.id.to_s) do
        DeveloperApps.serialize_for(by) do
          application.lock!
          existing = application.collaborators.find_by(email: collaborator.email)
          next collaborator = invite_again!(existing, by:) if existing

          check_limits!(application, by:)
          collaborator.paper_trail_event = "invite"
          collaborator.save!
        end
      end
      DeveloperAppMailer.invited(collaborator).deliver_later
      collaborator
    rescue ActiveRecord::RecordInvalid => error
      raise Error, "#{error.record.errors.full_messages.to_sentence}."
    end

    # Ties the invitation to the member who accepts, and turns on developer
    # mode so they can open the app.
    def accept!(collaborator, user:)
      collaborator.with_lock do
        application = collaborator.application
        raise Error, "#{application.name} no longer takes collaborators." unless application.third_party?
        raise Error, "You manage #{application.name} already." if application.developed_by?(user)

        change!(collaborator, :accept, user:, accepted_at: Time.current)
      end
      DeveloperMode.set!(user, enabled: true)
    rescue ActiveRecord::RecordNotUnique
      # The member accepted invitations to two of their addresses at once.
      raise Error, "You manage this app already."
    end

    def decline!(collaborator) = collaborator.with_lock { change!(collaborator, :decline) }

    # Takes an open invitation back, or removes a collaborator.
    def end!(collaborator)
      collaborator.with_lock { change!(collaborator, collaborator.pending? ? :cancel : :remove) }
    end

    private

    def invite_again!(collaborator, by:)
      raise Error, "#{collaborator.email} was invited already." if collaborator.pending?
      raise Error, "#{collaborator.email} is a collaborator already." if collaborator.accepted?
      raise Error, "You invited #{collaborator.email} a short time ago. Try again in an hour." if collaborator.invited_at > REINVITE_AFTER.ago

      check_limits!(collaborator.application, by:)
      change!(collaborator, :reinvite, user: nil, accepted_at: nil, invited_by: by, invited_at: Time.current)
      collaborator
    end

    def check_limits!(application, by:)
      raise Error, "An app can have at most #{MAX_COLLABORATORS} collaborators." if application.collaborators.current.count >= MAX_COLLABORATORS

      raise Error, "You sent too many invitations today. Try again tomorrow." if sent_today(by) >= MAX_PER_DAY
    end

    # Counts the versions, not the rows: a row goes away with its app, and
    # holds only the last invitation to an address.
    def sent_today(member)
      PaperTrail::Version.where(item_type: "DeveloperAppCollaborator", event: %w[invite reinvite],
                                whodunnit: member.id.to_s, created_at: 1.day.ago..).count
    end

    def change!(collaborator, event, **attributes)
      collaborator.assign_attributes(attributes)
      collaborator.paper_trail_event = event.to_s
      collaborator.public_send(:"#{event}!")
    rescue AASM::InvalidTransition
      raise Error, "This invitation was answered or changed already."
    end

  end
end
