# frozen_string_literal: true

# The parent of the engine controllers in the admin panel (Mission Control and
# Audits1984, see config/application.rb). The engines know nothing about
# Pundit, so the check is here for all their pages.
class Admin::EngineController < Admin::BaseController
  before_action { authorize :page, :engine? }

end
