# frozen_string_literal: true

# Ties what an admin view shows to the policy that its controller checks, so
# a button never shows for an action that would be refused. Never test a role
# in a view (spec/ui/view_conventions_spec.rb).
module AdminPolicyHelper
  # The admin panel policy of a record, a class or :page. Works on every page,
  # because the top bar and the command bar show admin links outside the panel.
  def admin_policy(record, user: current_user) = Pundit.policy!(user, [:admin, record])

  # Renders the block only when the policy allows the action:
  #
  #   <%= admin_tool @patch, :update? do %> ... <% end %>
  def admin_tool(record, query, &) = (capture(&) if admin_policy(record).public_send(query))

end
