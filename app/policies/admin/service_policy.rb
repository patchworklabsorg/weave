# frozen_string_literal: true

# Services, their API keys and their webhooks. Any admin may look. Only a
# superadmin changes them: a key reads the directory, and a webhook sends user
# data out of Weave.
class Admin::ServicePolicy < Admin::BasePolicy
  def index? = admin?

  def show? = admin?

  def create? = superadmin?

  # Everything that changes the service, its keys or its webhooks.
  def manage? = superadmin?

  def update? = manage?

  def destroy? = manage?

  def activate? = manage?

  def deactivate? = manage?

  def suspend? = manage?

end
