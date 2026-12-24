# frozen_string_literal: true

# DROP COLUMN and UPDATE leave the old bytes in the table files. VACUUM FULL
# writes the tables again without them. ANALYZE replaces the sample values that
# Postgres keeps for its planner (pg_stats). It locks each table for a moment:
# they are small.
class RewriteTablesWithoutPlaintextPii < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    safety_assured { execute "VACUUM (FULL, ANALYZE) users, email_addresses, versions" }
  end

  def down; end

end
