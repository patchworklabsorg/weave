# frozen_string_literal: true

# Where each PaperTrail version came from (see
# ApplicationController#info_for_paper_trail). Empty for a change outside a
# request (a job, a console) and for the versions from before.
class AddRequestOriginToVersions < ActiveRecord::Migration[8.1]
  def change
    add_column :versions, :ip, :string
    add_column :versions, :user_agent, :string
  end

end
