# frozen_string_literal: true

# The list of members under 18 and the parents on file for each one. It has no
# parent's name or address. Changing them follows Admin::UserPolicy.
class Admin::GuardianContactPolicy < Admin::BasePolicy
  def index? = admin?

end
