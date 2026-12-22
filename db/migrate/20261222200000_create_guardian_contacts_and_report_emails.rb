# frozen_string_literal: true

# The parents and guardians of a member under 18 (see GuardianContact), and
# the monthly reports that an app sends through Weave (see MonthlyReports).
# New tables only: no guardian gets a report until they ask for it.
class CreateGuardianContactsAndReportEmails < ActiveRecord::Migration[8.1]
  def change
    create_table :guardian_contacts do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.text :name_ciphertext
      t.text :email_ciphertext
      t.datetime :confirmed_at
      t.boolean :monthly_reports, null: false, default: false
      t.datetime :reports_chosen_at
      t.references :reports_chosen_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :added_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :asked_at
      t.timestamps
    end

    create_table :report_opt_outs do |t|
      t.references :user, index: false, foreign_key: { on_delete: :cascade }
      t.string :email_digest
      t.string :kind, null: false
      t.timestamps
      t.index [:user_id, :kind], unique: true
      t.index [:email_digest, :kind], unique: true
      t.check_constraint "(user_id IS NULL) <> (email_digest IS NULL)", name: "report_opt_outs_one_subject"
    end

    create_table :report_emails do |t|
      t.references :application, null: false, index: false, foreign_key: { to_table: :oauth_applications, on_delete: :cascade }
      t.references :user, foreign_key: { on_delete: :cascade }
      t.references :guardian_contact, foreign_key: { on_delete: :cascade }
      t.string :reference, null: false
      t.string :recipient_key, null: false
      t.string :kind, null: false
      t.string :status, null: false, default: "queued"
      t.text :to_ciphertext
      t.text :content_ciphertext
      t.datetime :sent_at
      t.timestamps
      t.index [:application_id, :reference, :recipient_key], unique: true, name: "index_report_emails_on_reference_and_recipient"
      t.index :created_at
    end
  end

end
