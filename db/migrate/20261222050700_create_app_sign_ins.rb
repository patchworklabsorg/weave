# frozen_string_literal: true

# Which member signed in to which app (see AppSignIn, issue #292), and one
# open row for each pair that has a live token today.
class CreateAppSignIns < ActiveRecord::Migration[8.1]
  def up
    create_table :app_sign_ins do |t|
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :application, null: false, index: false,
                                 foreign_key: { to_table: :oauth_applications, on_delete: :cascade }
      t.string :subject, null: false
      t.boolean :email_shared, null: false, default: false
      t.datetime :first_signed_in_at, null: false
      t.datetime :last_signed_in_at, null: false
      t.datetime :ended_at
      t.timestamps
      t.index [:user_id, :application_id], unique: true
      t.index :application_id
    end

    # A plain insert into the new table: no lock on the tokens or users.
    safety_assured do
      execute <<~SQL.squish
        INSERT INTO app_sign_ins (user_id, application_id, subject, email_shared, first_signed_in_at,
                                  last_signed_in_at, created_at, updated_at)
        SELECT users.id, tokens.application_id, users.p_id,
               bool_or('email' = ANY (string_to_array(coalesce(tokens.scopes, ''), ' '))),
               min(tokens.created_at), max(tokens.created_at), now(), now()
        FROM oauth_access_tokens tokens
        JOIN users ON users.id = tokens.resource_owner_id
        JOIN oauth_applications ON oauth_applications.id = tokens.application_id
        WHERE tokens.revoked_at IS NULL AND users.p_id IS NOT NULL
        GROUP BY users.id, tokens.application_id, users.p_id
      SQL
    end
  end

  def down
    drop_table :app_sign_ins
  end

end
