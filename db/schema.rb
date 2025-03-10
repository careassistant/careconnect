# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.0].define(version: 2025_03_09_221909) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "calendar_attendees", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "event_id"
    t.string "participant_type"
    t.uuid "participant_id"
    t.string "role"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["event_id"], name: "index_calendar_attendees_on_event_id"
    t.index ["participant_type", "participant_id"], name: "index_calendar_attendees_on_participant"
  end

  create_table "calendar_events", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "owner_type"
    t.uuid "owner_id"
    t.integer "status"
    t.string "title"
    t.text "description"
    t.datetime "starts_at"
    t.datetime "ends_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["owner_type", "owner_id"], name: "index_calendar_events_on_owner"
    t.index ["starts_at", "ends_at"], name: "index_calendar_events_on_starts_at_and_ends_at"
    t.index ["status"], name: "index_calendar_events_on_status"
  end

  create_table "calendar_schedules", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "owner_type"
    t.uuid "owner_id"
    t.integer "status"
    t.integer "occurrence"
    t.string "title"
    t.text "description"
    t.text "rrule"
    t.datetime "starts_at"
    t.datetime "ends_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ends_at"], name: "index_calendar_schedules_on_ends_at"
    t.index ["occurrence"], name: "index_calendar_schedules_on_occurrence"
    t.index ["owner_type", "owner_id"], name: "index_calendar_schedules_on_owner"
    t.index ["starts_at"], name: "index_calendar_schedules_on_starts_at"
    t.index ["status"], name: "index_calendar_schedules_on_status"
  end

  create_table "calendar_working_hours", force: :cascade do |t|
    t.string "owner_type"
    t.uuid "owner_id"
    t.integer "wday"
    t.integer "opening"
    t.integer "closing"
    t.integer "slots", default: 1
    t.string "timezone", default: "Asia/Manila"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["owner_type", "owner_id"], name: "index_calendar_working_hours_on_owner"
  end

  create_table "contact_records", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "type"
    t.string "identity"
    t.string "title"
    t.boolean "primary"
    t.string "address_line_1"
    t.string "address_line_2"
    t.string "state"
    t.string "city"
    t.string "zipcode"
    t.string "country_code", limit: 3
    t.float "lat"
    t.float "lng"
    t.string "owner_type"
    t.uuid "owner_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["identity"], name: "index_contact_records_on_identity"
    t.index ["owner_type", "owner_id"], name: "index_contact_records_on_owner"
    t.index ["type", "owner_type", "identity"], name: "index_on_contact_records_polymorphic_identity", unique: true
    t.index ["type", "owner_type", "owner_id", "primary"], name: "index_on_contact_records_polymorphic_primary"
    t.index ["type"], name: "index_contact_records_on_type"
  end

  create_table "conversation_records", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "channel_type"
    t.uuid "channel_id"
    t.string "author_type"
    t.uuid "author_id"
    t.string "recipient_type"
    t.uuid "recipient_id"
    t.string "message_identifier"
    t.string "subject"
    t.text "body"
    t.jsonb "messages"
    t.datetime "received_at"
    t.datetime "sent_at"
    t.datetime "read_at"
    t.datetime "unsent_at"
    t.datetime "removed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["author_type", "author_id"], name: "index_conversation_records_on_author"
    t.index ["channel_type", "channel_id"], name: "index_conversation_records_on_channel"
    t.index ["created_at"], name: "index_conversation_records_on_created_at"
    t.index ["message_identifier"], name: "index_conversation_records_on_message_identifier"
    t.index ["recipient_type", "recipient_id"], name: "index_conversation_records_on_recipient"
    t.index ["sent_at"], name: "index_conversation_records_on_sent_at"
  end

  create_table "conversation_threads", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.bigint "record_id"
    t.string "author_type"
    t.uuid "author_id"
    t.string "recipient_type"
    t.uuid "recipient_id"
    t.string "message_identifier"
    t.integer "status"
    t.string "subject"
    t.text "body"
    t.datetime "received_at"
    t.datetime "sent_at"
    t.datetime "read_at"
    t.datetime "unsent_at"
    t.datetime "removed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["author_type", "author_id"], name: "index_conversation_threads_on_author"
    t.index ["created_at"], name: "index_conversation_threads_on_created_at"
    t.index ["message_identifier"], name: "index_conversation_threads_on_message_identifier"
    t.index ["recipient_type", "recipient_id"], name: "index_conversation_threads_on_recipient"
    t.index ["record_id"], name: "index_conversation_threads_on_record_id"
    t.index ["sent_at"], name: "index_conversation_threads_on_sent_at"
  end

  create_table "identities", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id"
    t.integer "medium"
    t.string "identifier"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["medium", "identifier"], name: "index_identities_on_medium_and_identifier", unique: true
    t.index ["user_id"], name: "index_identities_on_user_id"
  end

  create_table "patient_accounts", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.integer "sign_in_count", default: 0, null: false
    t.datetime "current_sign_in_at"
    t.datetime "last_sign_in_at"
    t.string "current_sign_in_ip"
    t.string "last_sign_in_ip"
    t.string "confirmation_token"
    t.datetime "confirmed_at"
    t.datetime "confirmation_sent_at"
    t.string "unconfirmed_email"
    t.integer "failed_attempts", default: 0, null: false
    t.string "unlock_token"
    t.datetime "locked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["confirmation_token"], name: "index_patient_accounts_on_confirmation_token", unique: true
    t.index ["email"], name: "index_patient_accounts_on_email", unique: true
    t.index ["reset_password_token"], name: "index_patient_accounts_on_reset_password_token", unique: true
    t.index ["unlock_token"], name: "index_patient_accounts_on_unlock_token", unique: true
  end

  create_table "patient_clinical_tests", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "account_id"
    t.string "name"
    t.text "summary"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_patient_clinical_tests_on_account_id"
  end

  create_table "patient_journals", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "account_id"
    t.text "entry"
    t.integer "status"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_patient_journals_on_account_id"
  end

  create_table "patient_records", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "account_id"
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.string "citizenship"
    t.date "birth_date"
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_patient_records_on_account_id"
  end

  create_table "practitioner_accounts", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.integer "sign_in_count", default: 0, null: false
    t.datetime "current_sign_in_at"
    t.datetime "last_sign_in_at"
    t.string "current_sign_in_ip"
    t.string "last_sign_in_ip"
    t.string "confirmation_token"
    t.datetime "confirmed_at"
    t.datetime "confirmation_sent_at"
    t.string "unconfirmed_email"
    t.integer "failed_attempts", default: 0, null: false
    t.string "unlock_token"
    t.datetime "locked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["confirmation_token"], name: "index_practitioner_accounts_on_confirmation_token", unique: true
    t.index ["email"], name: "index_practitioner_accounts_on_email", unique: true
    t.index ["reset_password_token"], name: "index_practitioner_accounts_on_reset_password_token", unique: true
    t.index ["unlock_token"], name: "index_practitioner_accounts_on_unlock_token", unique: true
  end

  create_table "practitioner_organizations", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name"
    t.text "summary"
    t.text "details"
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "practitioner_records", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "organization_id"
    t.uuid "account_id"
    t.integer "role"
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.string "citizenship"
    t.date "birth_date"
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.text "summary"
    t.text "details"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_practitioner_records_on_account_id"
    t.index ["organization_id"], name: "index_practitioner_records_on_organization_id"
    t.index ["role"], name: "index_practitioner_records_on_role"
  end

  create_table "users", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "first_name"
    t.string "last_name"
    t.string "default_avatar"
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.integer "sign_in_count", default: 0, null: false
    t.datetime "current_sign_in_at"
    t.datetime "last_sign_in_at"
    t.string "current_sign_in_ip"
    t.string "last_sign_in_ip"
    t.string "confirmation_token"
    t.datetime "confirmed_at"
    t.datetime "confirmation_sent_at"
    t.string "unconfirmed_email"
    t.integer "failed_attempts", default: 0, null: false
    t.string "unlock_token"
    t.datetime "locked_at"
    t.string "locale"
    t.string "timezone"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["confirmation_token"], name: "index_users_on_confirmation_token", unique: true
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["unlock_token"], name: "index_users_on_unlock_token", unique: true
  end
end
