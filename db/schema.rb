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

ActiveRecord::Schema[8.0].define(version: 2026_07_26_065613) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "paradedb.pg_search"
  enable_extension "pg_catalog.plpgsql"
  enable_extension "shared_extensions.hstore"
  enable_extension "shared_extensions.uuid-ossp"
  enable_extension "shared_extensions.vector"

  create_table "accounts", force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.integer "status"
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.string "current_tenant_name"
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.jsonb "features"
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
    t.index ["confirmation_token"], name: "index_accounts_on_confirmation_token", unique: true
    t.index ["email"], name: "index_accounts_on_email", unique: true
    t.index ["reset_password_token"], name: "index_accounts_on_reset_password_token", unique: true
    t.index ["status"], name: "index_accounts_on_status"
    t.index ["unlock_token"], name: "index_accounts_on_unlock_token", unique: true
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "activities", force: :cascade do |t|
    t.string "trackable_type"
    t.bigint "trackable_id"
    t.string "owner_type"
    t.bigint "owner_id"
    t.string "subject_type"
    t.uuid "subject_id"
    t.string "key"
    t.jsonb "parameters"
    t.string "recipient_type"
    t.bigint "recipient_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["owner_id", "owner_type"], name: "index_activities_on_owner_id_and_owner_type"
    t.index ["owner_type", "owner_id"], name: "index_activities_on_owner"
    t.index ["recipient_id", "recipient_type"], name: "index_activities_on_recipient_id_and_recipient_type"
    t.index ["recipient_type", "recipient_id"], name: "index_activities_on_recipient"
    t.index ["subject_type", "subject_id"], name: "index_activities_on_subject"
    t.index ["trackable_id", "trackable_type"], name: "index_activities_on_trackable_id_and_trackable_type"
    t.index ["trackable_type", "trackable_id"], name: "index_activities_on_trackable"
  end

  create_table "admins", force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.integer "sign_in_count", default: 0, null: false
    t.datetime "current_sign_in_at"
    t.datetime "last_sign_in_at"
    t.string "current_sign_in_ip"
    t.string "last_sign_in_ip"
    t.integer "failed_attempts", default: 0, null: false
    t.string "unlock_token"
    t.datetime "locked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_admins_on_email", unique: true
    t.index ["reset_password_token"], name: "index_admins_on_reset_password_token", unique: true
    t.index ["unlock_token"], name: "index_admins_on_unlock_token", unique: true
  end

  create_table "assistant_ai_models", force: :cascade do |t|
    t.string "model_id", null: false
    t.string "name", null: false
    t.string "provider", null: false
    t.string "family"
    t.datetime "model_created_at"
    t.integer "context_window"
    t.integer "max_output_tokens"
    t.date "knowledge_cutoff"
    t.jsonb "modalities", default: {}
    t.jsonb "capabilities", default: []
    t.jsonb "pricing", default: {}
    t.jsonb "metadata", default: {}
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["capabilities"], name: "index_assistant_ai_models_on_capabilities", using: :gin
    t.index ["family"], name: "index_assistant_ai_models_on_family"
    t.index ["modalities"], name: "index_assistant_ai_models_on_modalities", using: :gin
    t.index ["provider", "model_id"], name: "index_assistant_ai_models_on_provider_and_model_id", unique: true
    t.index ["provider"], name: "index_assistant_ai_models_on_provider"
  end

  create_table "assistant_chats", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "assistant_ai_model_id"
    t.bigint "account_id"
    t.text "agent"
    t.bigint "parent_id"
    t.integer "status", default: 0
    t.jsonb "ai_session", default: {}, null: false
    t.bigint "spawning_tool_call_id"
    t.integer "depth", default: 0, null: false
    t.text "goal"
    t.index ["account_id"], name: "index_assistant_chats_on_account_id"
    t.index ["agent"], name: "index_assistant_chats_on_agent"
    t.index ["ai_session"], name: "index_assistant_chats_on_ai_session", using: :gin
    t.index ["assistant_ai_model_id"], name: "index_assistant_chats_on_assistant_ai_model_id"
    t.index ["parent_id"], name: "index_assistant_chats_on_parent_id"
    t.index ["spawning_tool_call_id"], name: "index_assistant_chats_on_spawning_tool_call_id"
    t.index ["status"], name: "index_assistant_chats_on_status"
  end

  create_table "assistant_messages", force: :cascade do |t|
    t.string "role", null: false
    t.string "status"
    t.text "content"
    t.json "content_raw"
    t.text "thinking_text"
    t.text "thinking_signature"
    t.integer "thinking_tokens"
    t.integer "input_tokens"
    t.integer "output_tokens"
    t.integer "cached_tokens"
    t.integer "cache_creation_tokens"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "assistant_chat_id", null: false
    t.bigint "assistant_ai_model_id"
    t.bigint "assistant_tool_call_id"
    t.bigint "account_id"
    t.boolean "tool_success"
    t.string "kind"
    t.index ["account_id"], name: "index_assistant_messages_on_account_id"
    t.index ["assistant_ai_model_id"], name: "index_assistant_messages_on_assistant_ai_model_id"
    t.index ["assistant_chat_id"], name: "index_assistant_messages_on_assistant_chat_id"
    t.index ["assistant_tool_call_id"], name: "index_assistant_messages_on_assistant_tool_call_id"
    t.index ["created_at"], name: "index_assistant_messages_on_created_at"
    t.index ["kind"], name: "index_assistant_messages_on_kind", where: "(kind IS NOT NULL)"
    t.index ["role"], name: "index_assistant_messages_on_role"
    t.index ["status"], name: "index_assistant_messages_on_status", where: "(status IS NOT NULL)"
  end

  create_table "assistant_tool_calls", force: :cascade do |t|
    t.string "tool_call_id", null: false
    t.string "name", null: false
    t.text "thought_signature"
    t.jsonb "arguments", default: {}
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "assistant_message_id", null: false
    t.index ["assistant_message_id"], name: "index_assistant_tool_calls_on_assistant_message_id"
    t.index ["name"], name: "index_assistant_tool_calls_on_name"
    t.index ["tool_call_id"], name: "index_assistant_tool_calls_on_tool_call_id", unique: true
  end

  create_table "audits", force: :cascade do |t|
    t.integer "auditable_id"
    t.string "auditable_type"
    t.integer "associated_id"
    t.string "associated_type"
    t.integer "user_id"
    t.string "user_type"
    t.string "username"
    t.string "action"
    t.jsonb "audited_changes"
    t.integer "version", default: 0
    t.string "comment"
    t.string "remote_address"
    t.string "request_uuid"
    t.datetime "created_at"
    t.index ["associated_type", "associated_id"], name: "associated_index"
    t.index ["auditable_type", "auditable_id", "version"], name: "auditable_index"
    t.index ["created_at"], name: "index_audits_on_created_at"
    t.index ["request_uuid"], name: "index_audits_on_request_uuid"
    t.index ["user_id", "user_type"], name: "user_index"
  end

  create_table "calendar_attendees", force: :cascade do |t|
    t.bigint "event_id"
    t.string "participant_type"
    t.bigint "participant_id"
    t.string "role"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["event_id"], name: "index_calendar_attendees_on_event_id"
    t.index ["participant_type", "participant_id"], name: "index_calendar_attendees_on_participant"
  end

  create_table "calendar_events", force: :cascade do |t|
    t.string "owner_type"
    t.bigint "owner_id"
    t.string "customer_type"
    t.bigint "customer_id"
    t.bigint "working_hour_id"
    t.integer "status"
    t.string "title"
    t.text "description"
    t.datetime "starts_at"
    t.datetime "ends_at"
    t.datetime "checkin_at"
    t.vector "embedding", limit: 1024
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "position"
    t.date "list_date"
    t.index ["created_at"], name: "index_calendar_events_on_created_at"
    t.index ["customer_type", "customer_id", "list_date"], name: "index_calendar_events_on_active_customer_day", unique: true, where: "((customer_id IS NOT NULL) AND (status = ANY (ARRAY[0, 3, 4])))"
    t.index ["customer_type", "customer_id"], name: "index_calendar_events_on_customer"
    t.index ["embedding"], name: "index_calendar_events_on_embedding", opclass: :vector_cosine_ops, using: :ivfflat
    t.index ["list_date"], name: "index_calendar_events_on_list_date"
    t.index ["owner_type", "owner_id", "starts_at", "ends_at"], name: "index_calendar_events_on_owner_and_span"
    t.index ["owner_type", "owner_id"], name: "index_calendar_events_on_owner"
    t.index ["starts_at", "ends_at"], name: "index_calendar_events_on_starts_at_and_ends_at"
    t.index ["status"], name: "index_calendar_events_on_status"
    t.index ["working_hour_id"], name: "index_calendar_events_on_working_hour_id"
  end

  create_table "calendar_schedules", force: :cascade do |t|
    t.string "owner_type"
    t.bigint "owner_id"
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
    t.bigint "owner_id"
    t.integer "wday"
    t.integer "opening"
    t.integer "closing"
    t.integer "slots", default: 30
    t.string "timezone", default: "Asia/Manila"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["closing"], name: "index_calendar_working_hours_on_closing"
    t.index ["opening"], name: "index_calendar_working_hours_on_opening"
    t.index ["owner_type", "owner_id"], name: "index_calendar_working_hours_on_owner"
    t.index ["wday"], name: "index_calendar_working_hours_on_wday"
  end

  create_table "catalog_products", force: :cascade do |t|
    t.string "name"
    t.string "code"
    t.string "slug"
    t.text "description"
    t.integer "status"
    t.integer "unit_value", default: 1
    t.string "unit_type", default: "pcs"
    t.string "sku", null: false
    t.integer "stock_count", default: 0, null: false
    t.boolean "track_inventory", default: true, null: false
    t.integer "low_stock_threshold", default: 5
    t.decimal "weight_value", precision: 8, scale: 3
    t.string "weight_unit", default: "kg"
    t.vector "embedding", limit: 1024
    t.integer "price_cents", default: 0, null: false
    t.string "price_currency", default: "PHP", null: false
    t.datetime "deleted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "commission_rate", default: 0, null: false
    t.integer "max_commission_rate", default: 40, null: false
    t.index ["code"], name: "index_catalog_products_on_code"
    t.index ["embedding"], name: "index_catalog_products_on_embedding", opclass: :vector_cosine_ops, using: :ivfflat
    t.index ["id", "name", "description"], name: "catalog_products_search_idx", using: :bm25, with: { key_field: "id" }
    t.index ["slug"], name: "index_catalog_products_on_slug", unique: true, where: "(slug IS NOT NULL)"
    t.index ["status"], name: "index_catalog_products_on_status"
  end

  create_table "catalog_services", force: :cascade do |t|
    t.string "name"
    t.string "code"
    t.string "slug"
    t.text "description"
    t.integer "status"
    t.vector "embedding", limit: 1024
    t.integer "price_cents", default: 0, null: false
    t.string "price_currency", default: "PHP", null: false
    t.datetime "deleted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "commission_rate", default: 0, null: false
    t.integer "max_commission_rate", default: 40, null: false
    t.index ["code"], name: "index_catalog_services_on_code"
    t.index ["embedding"], name: "index_catalog_services_on_embedding", opclass: :vector_cosine_ops, using: :ivfflat
    t.index ["id", "name", "description"], name: "catalog_services_search_idx", using: :bm25, with: { key_field: "id" }
    t.index ["slug"], name: "index_catalog_services_on_slug", unique: true, where: "(slug IS NOT NULL)"
    t.index ["status"], name: "index_catalog_services_on_status"
  end

  create_table "commerce_cashiers", force: :cascade do |t|
    t.string "state"
    t.bigint "branch_id"
    t.bigint "account_id"
    t.integer "opening_cash_cents", default: 0, null: false
    t.string "opening_cash_currency", default: "PHP", null: false
    t.integer "closing_cash_cents", default: 0
    t.string "closing_cash_currency", default: "PHP", null: false
    t.integer "orders_total_cents", default: 0, null: false
    t.string "orders_total_currency", default: "PHP", null: false
    t.integer "invoices_total_cents", default: 0, null: false
    t.string "invoices_total_currency", default: "PHP", null: false
    t.datetime "opened_at"
    t.datetime "closed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "auto_closed", default: false, null: false
    t.index ["account_id"], name: "index_commerce_cashiers_on_account_id"
    t.index ["account_id"], name: "index_open_cashier_per_account", unique: true, where: "((state)::text = 'open'::text)"
    t.index ["branch_id"], name: "index_commerce_cashiers_on_branch_id"
    t.index ["closed_at"], name: "index_commerce_cashiers_on_closed_at", where: "(closed_at IS NOT NULL)"
    t.index ["created_at"], name: "index_commerce_cashiers_on_created_at"
    t.index ["opened_at"], name: "index_commerce_cashiers_on_opened_at", where: "(opened_at IS NOT NULL)"
    t.index ["state"], name: "index_commerce_cashiers_on_state"
  end

  create_table "commerce_commission_payouts", force: :cascade do |t|
    t.bigint "commission_id", null: false
    t.bigint "invoice_id", null: false
    t.integer "amount_cents", default: 0, null: false
    t.string "amount_currency", default: "PHP", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["commission_id"], name: "index_commerce_commission_payouts_on_commission_id"
    t.index ["invoice_id"], name: "index_commerce_commission_payouts_on_invoice_id"
  end

  create_table "commerce_commissions", force: :cascade do |t|
    t.string "recipient_type"
    t.bigint "recipient_id"
    t.bigint "invoice_id", null: false
    t.string "status", default: "pending", null: false
    t.string "direction", null: false
    t.integer "commission_rate", null: false
    t.integer "base_amount_cents", default: 0, null: false
    t.string "base_amount_currency", default: "PHP", null: false
    t.integer "commission_amount_cents", default: 0, null: false
    t.string "commission_amount_currency", default: "PHP", null: false
    t.integer "tip_amount_cents", default: 0, null: false
    t.string "tip_amount_currency", default: "PHP", null: false
    t.datetime "completed_at"
    t.datetime "cancelled_at"
    t.datetime "invoiced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "guarantee", default: false, null: false
    t.boolean "manual", default: false, null: false
    t.string "note"
    t.date "earned_on"
    t.index ["direction"], name: "index_commerce_commissions_on_direction"
    t.index ["guarantee"], name: "index_commerce_commissions_on_guarantee"
    t.index ["invoice_id"], name: "index_commerce_commissions_on_invoice_id"
    t.index ["manual"], name: "index_commerce_commissions_on_manual"
    t.index ["recipient_type", "recipient_id"], name: "index_commerce_commissions_on_recipient", where: "(recipient_id IS NOT NULL)"
    t.index ["status"], name: "index_commerce_commissions_on_status"
  end

  create_table "commerce_invoice_items", force: :cascade do |t|
    t.integer "amount_cents", default: 0, null: false
    t.string "amount_currency", default: "PHP", null: false
    t.string "kind"
    t.string "direction"
    t.bigint "invoice_id"
    t.string "reference_type"
    t.bigint "reference_id"
    t.string "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["direction"], name: "index_commerce_invoice_items_on_direction"
    t.index ["invoice_id"], name: "index_commerce_invoice_items_on_invoice_id"
    t.index ["kind"], name: "index_commerce_invoice_items_on_kind"
    t.index ["reference_type", "reference_id"], name: "index_commerce_invoice_items_on_reference", where: "(reference_id IS NOT NULL)"
  end

  create_table "commerce_invoices", force: :cascade do |t|
    t.integer "subtotal_cents", default: 0, null: false
    t.string "subtotal_currency", default: "PHP", null: false
    t.integer "total_cents", default: 0, null: false
    t.string "total_currency", default: "PHP", null: false
    t.string "receipt_number"
    t.string "status"
    t.string "direction"
    t.string "recipient_type"
    t.bigint "recipient_id"
    t.bigint "cashier_id"
    t.bigint "billing_address_id"
    t.string "reference"
    t.integer "position"
    t.datetime "issued_at"
    t.datetime "partially_paid_at"
    t.datetime "paid_at"
    t.datetime "void_at"
    t.datetime "disputed_at"
    t.datetime "written_off_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["billing_address_id"], name: "index_commerce_invoices_on_billing_address_id", where: "(billing_address_id IS NOT NULL)"
    t.index ["cashier_id"], name: "index_commerce_invoices_on_cashier_id", where: "(cashier_id IS NOT NULL)"
    t.index ["created_at"], name: "index_commerce_invoices_on_created_at"
    t.index ["direction"], name: "index_commerce_invoices_on_direction"
    t.index ["receipt_number"], name: "index_commerce_invoices_on_receipt_number", unique: true
    t.index ["recipient_type", "recipient_id"], name: "index_commerce_invoices_on_recipient", where: "(recipient_id IS NOT NULL)"
    t.index ["reference"], name: "index_commerce_invoices_on_reference", where: "(reference IS NOT NULL)"
    t.index ["status"], name: "index_commerce_invoices_on_status"
  end

  create_table "commerce_order_items", force: :cascade do |t|
    t.integer "base_amount_cents", default: 0, null: false
    t.string "base_amount_currency", default: "PHP", null: false
    t.integer "unit_price_cents", default: 0, null: false
    t.string "unit_price_currency", default: "PHP", null: false
    t.integer "amount_cents", default: 0, null: false
    t.string "amount_currency", default: "PHP", null: false
    t.string "kind", default: "service", null: false
    t.string "direction", null: false
    t.string "amount_type", default: "fixed", null: false
    t.bigint "order_id", null: false
    t.string "catalog_item_type"
    t.bigint "catalog_item_id"
    t.string "description"
    t.integer "unit_qty", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["catalog_item_type", "catalog_item_id"], name: "index_commerce_order_items_on_catalog_item", where: "(catalog_item_id IS NOT NULL)"
    t.index ["direction"], name: "index_commerce_order_items_on_direction"
    t.index ["kind"], name: "index_commerce_order_items_on_kind"
    t.index ["order_id"], name: "index_commerce_order_items_on_order_id"
  end

  create_table "commerce_orders", force: :cascade do |t|
    t.integer "subtotal_cents", default: 0, null: false
    t.string "subtotal_currency", default: "PHP", null: false
    t.integer "total_cents", default: 0, null: false
    t.string "total_currency", default: "PHP", null: false
    t.string "status", default: "draft", null: false
    t.string "receipt_number"
    t.string "customer_type"
    t.bigint "customer_id"
    t.string "created_by_type"
    t.bigint "created_by_id"
    t.bigint "cashier_id"
    t.string "attendant_type"
    t.bigint "attendant_id"
    t.string "station_type"
    t.bigint "station_id"
    t.bigint "delivery_address_id"
    t.string "cancelled_by_type"
    t.bigint "cancelled_by_id"
    t.bigint "invoice_id"
    t.string "cancellation_reason"
    t.text "notes"
    t.datetime "pending_at"
    t.datetime "confirmed_at"
    t.datetime "in_progress_at"
    t.datetime "completed_at"
    t.datetime "cancelled_at"
    t.datetime "refunded_at"
    t.datetime "invoiced_at"
    t.datetime "checking_out_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["attendant_type", "attendant_id"], name: "index_commerce_orders_on_attendant", where: "(attendant_id IS NOT NULL)"
    t.index ["cancelled_by_type", "cancelled_by_id"], name: "index_commerce_orders_on_cancelled_by"
    t.index ["cashier_id"], name: "index_commerce_orders_on_cashier_id", where: "(cashier_id IS NOT NULL)"
    t.index ["created_at"], name: "index_commerce_orders_on_created_at"
    t.index ["created_by_type", "created_by_id"], name: "index_commerce_orders_on_created_by"
    t.index ["customer_type", "customer_id"], name: "index_commerce_orders_on_customer", where: "(customer_id IS NOT NULL)"
    t.index ["delivery_address_id"], name: "index_commerce_orders_on_delivery_address_id", where: "(delivery_address_id IS NOT NULL)"
    t.index ["invoice_id"], name: "index_commerce_orders_on_invoice_id"
    t.index ["receipt_number"], name: "index_commerce_orders_on_receipt_number", unique: true
    t.index ["station_type", "station_id"], name: "index_commerce_orders_on_station", where: "(station_id IS NOT NULL)"
    t.index ["status"], name: "index_commerce_orders_on_status"
  end

  create_table "commerce_payments", force: :cascade do |t|
    t.string "method"
    t.string "status"
    t.integer "tendered_cents", default: 0, null: false
    t.string "tendered_currency", default: "PHP", null: false
    t.integer "change_cents", default: 0, null: false
    t.string "change_currency", default: "PHP", null: false
    t.integer "amount_cents", default: 0, null: false
    t.string "amount_currency", default: "PHP", null: false
    t.bigint "invoice_id"
    t.string "description"
    t.datetime "completed_at"
    t.datetime "cancelled_at"
    t.datetime "failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["invoice_id"], name: "index_commerce_payments_on_invoice_id"
    t.index ["method"], name: "index_commerce_payments_on_method"
    t.index ["status"], name: "index_commerce_payments_on_status"
  end

  create_table "contact_records", force: :cascade do |t|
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
    t.string "owner_type"
    t.bigint "owner_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["identity"], name: "index_contact_records_on_identity"
    t.index ["owner_type", "owner_id"], name: "index_contact_records_on_owner"
    t.index ["type", "owner_type", "identity"], name: "index_on_contact_records_polymorphic_identity", unique: true
    t.index ["type", "owner_type", "owner_id", "primary"], name: "index_on_contact_records_polymorphic_primary"
    t.index ["type"], name: "index_contact_records_on_type"
  end

  create_table "conversation_records", force: :cascade do |t|
    t.string "owner_type"
    t.bigint "owner_id"
    t.string "channel_type"
    t.bigint "channel_id"
    t.string "recipient_type"
    t.bigint "recipient_id"
    t.integer "status"
    t.string "state"
    t.text "summary"
    t.datetime "archived_at"
    t.datetime "last_message_at"
    t.vector "embedding", limit: 1024
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["archived_at"], name: "index_conversation_records_on_archived_at"
    t.index ["channel_type", "channel_id"], name: "index_conversation_records_on_channel"
    t.index ["created_at"], name: "index_conversation_records_on_created_at"
    t.index ["last_message_at"], name: "index_conversation_records_on_last_message_at"
    t.index ["owner_type", "owner_id"], name: "index_conversation_records_on_owner"
    t.index ["recipient_type", "recipient_id"], name: "index_conversation_records_on_recipient"
    t.index ["status"], name: "index_conversation_records_on_status"
  end

  create_table "conversation_threads", force: :cascade do |t|
    t.bigint "record_id"
    t.string "author_type"
    t.bigint "author_id"
    t.string "recipient_type"
    t.bigint "recipient_id"
    t.string "message_identifier"
    t.integer "status"
    t.integer "role"
    t.string "subject"
    t.text "body"
    t.text "llm_message_dump"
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
    t.index ["role"], name: "index_conversation_threads_on_role"
    t.index ["sent_at"], name: "index_conversation_threads_on_sent_at"
    t.index ["status"], name: "index_conversation_threads_on_status"
  end

  create_table "customer_records", force: :cascade do |t|
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.integer "civil_status"
    t.integer "age"
    t.date "birth_date"
    t.string "email"
    t.string "msisdn"
    t.string "address_line_1"
    t.string "address_line_2"
    t.string "state"
    t.string "city"
    t.string "zipcode"
    t.string "country_code", limit: 3
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.vector "embedding", limit: 1024
    t.tsvector "tsv_name"
    t.index ["birth_date"], name: "index_customer_records_on_birth_date"
    t.index ["created_at"], name: "index_customer_records_on_created_at"
    t.index ["email"], name: "index_customer_records_on_email"
    t.index ["embedding"], name: "index_customer_records_on_embedding", opclass: :vector_cosine_ops, using: :ivfflat
    t.index ["id", "name", "email", "msisdn", "address_line_1", "address_line_2", "state", "city", "country_code"], name: "customer_records_search_idx", using: :bm25, with: { key_field: "id" }
    t.index ["msisdn"], name: "index_customer_records_on_msisdn"
    t.index ["tsv_name"], name: "index_customer_records_on_tsv_name", using: :gin
  end

  create_table "good_job_batches", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "description"
    t.jsonb "serialized_properties"
    t.text "on_finish"
    t.text "on_success"
    t.text "on_discard"
    t.text "callback_queue_name"
    t.integer "callback_priority"
    t.datetime "enqueued_at"
    t.datetime "discarded_at"
    t.datetime "finished_at"
    t.datetime "jobs_finished_at"
  end

  create_table "good_job_executions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "active_job_id", null: false
    t.text "job_class"
    t.text "queue_name"
    t.jsonb "serialized_params"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.text "error"
    t.integer "error_event", limit: 2
    t.text "error_backtrace", array: true
    t.uuid "process_id"
    t.interval "duration"
    t.index ["active_job_id", "created_at"], name: "index_good_job_executions_on_active_job_id_and_created_at"
    t.index ["process_id", "created_at"], name: "index_good_job_executions_on_process_id_and_created_at"
  end

  create_table "good_job_processes", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "state"
    t.integer "lock_type", limit: 2
  end

  create_table "good_job_settings", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "key"
    t.jsonb "value"
    t.index ["key"], name: "index_good_job_settings_on_key", unique: true
  end

  create_table "good_jobs", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.text "queue_name"
    t.integer "priority"
    t.jsonb "serialized_params"
    t.datetime "scheduled_at"
    t.datetime "performed_at"
    t.datetime "finished_at"
    t.text "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "active_job_id"
    t.text "concurrency_key"
    t.text "cron_key"
    t.uuid "retried_good_job_id"
    t.datetime "cron_at"
    t.uuid "batch_id"
    t.uuid "batch_callback_id"
    t.boolean "is_discrete"
    t.integer "executions_count"
    t.text "job_class"
    t.integer "error_event", limit: 2
    t.text "labels", array: true
    t.uuid "locked_by_id"
    t.datetime "locked_at"
    t.index ["active_job_id", "created_at"], name: "index_good_jobs_on_active_job_id_and_created_at"
    t.index ["batch_callback_id"], name: "index_good_jobs_on_batch_callback_id", where: "(batch_callback_id IS NOT NULL)"
    t.index ["batch_id"], name: "index_good_jobs_on_batch_id", where: "(batch_id IS NOT NULL)"
    t.index ["concurrency_key", "created_at"], name: "index_good_jobs_on_concurrency_key_and_created_at"
    t.index ["concurrency_key"], name: "index_good_jobs_on_concurrency_key_when_unfinished", where: "(finished_at IS NULL)"
    t.index ["cron_key", "created_at"], name: "index_good_jobs_on_cron_key_and_created_at_cond", where: "(cron_key IS NOT NULL)"
    t.index ["cron_key", "cron_at"], name: "index_good_jobs_on_cron_key_and_cron_at_cond", unique: true, where: "(cron_key IS NOT NULL)"
    t.index ["finished_at"], name: "index_good_jobs_jobs_on_finished_at", where: "((retried_good_job_id IS NULL) AND (finished_at IS NOT NULL))"
    t.index ["labels"], name: "index_good_jobs_on_labels", where: "(labels IS NOT NULL)", using: :gin
    t.index ["locked_by_id"], name: "index_good_jobs_on_locked_by_id", where: "(locked_by_id IS NOT NULL)"
    t.index ["priority", "created_at"], name: "index_good_job_jobs_for_candidate_lookup", where: "(finished_at IS NULL)"
    t.index ["priority", "created_at"], name: "index_good_jobs_jobs_on_priority_created_at_when_unfinished", order: { priority: "DESC NULLS LAST" }, where: "(finished_at IS NULL)"
    t.index ["priority", "scheduled_at"], name: "index_good_jobs_on_priority_scheduled_at_unfinished_unlocked", where: "((finished_at IS NULL) AND (locked_by_id IS NULL))"
    t.index ["queue_name", "scheduled_at"], name: "index_good_jobs_on_queue_name_and_scheduled_at", where: "(finished_at IS NULL)"
    t.index ["scheduled_at"], name: "index_good_jobs_on_scheduled_at", where: "(finished_at IS NULL)"
  end

  create_table "identities", force: :cascade do |t|
    t.string "user_type"
    t.bigint "user_id"
    t.integer "medium"
    t.string "identifier"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "public_key"
    t.integer "sign_count", default: 0
    t.string "device_name"
    t.index ["medium", "identifier"], name: "index_identities_on_medium_and_identifier", unique: true
    t.index ["user_type", "user_id"], name: "index_identities_on_user"
  end

  create_table "org_affiliations", force: :cascade do |t|
    t.bigint "account_id"
    t.bigint "organization_id"
    t.bigint "roles", default: 0, null: false
    t.datetime "switched_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_org_affiliations_on_account_id"
    t.index ["organization_id"], name: "index_org_affiliations_on_organization_id"
    t.index ["roles"], name: "index_org_affiliations_on_roles"
  end

  create_table "organizations", force: :cascade do |t|
    t.string "name"
    t.string "tenant_name"
    t.integer "plan"
    t.integer "status"
    t.bigint "addons", default: 0, null: false
    t.text "summary"
    t.text "details"
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.jsonb "features"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.tsvector "tsv_name"
    t.string "currency", default: "PHP", null: false
    t.date "last_reconciled_on"
    t.index ["addons"], name: "index_organizations_on_addons"
    t.index ["plan"], name: "index_organizations_on_plan"
    t.index ["status"], name: "index_organizations_on_status"
    t.index ["tenant_name"], name: "index_organizations_on_tenant_name", unique: true
    t.index ["tsv_name"], name: "index_organizations_on_tsv_name", using: :gin
  end

  create_table "patient_accounts", force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.integer "civil_status"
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
    t.uuid "record_id"
    t.string "name"
    t.text "summary"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["record_id"], name: "index_patient_clinical_tests_on_record_id"
  end

  create_table "patient_journals", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "record_id"
    t.text "entry"
    t.integer "status"
    t.vector "embedding", limit: 1024
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["record_id"], name: "index_patient_journals_on_record_id"
    t.index ["status"], name: "index_patient_journals_on_status"
  end

  create_table "patient_permissions", force: :cascade do |t|
    t.bigint "account_id"
    t.uuid "record_id"
    t.bigint "provider_id"
    t.integer "status"
    t.datetime "requested_at"
    t.datetime "granted_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_patient_permissions_on_account_id"
    t.index ["provider_id"], name: "index_patient_permissions_on_provider_id"
    t.index ["record_id"], name: "index_patient_permissions_on_record_id"
    t.index ["status"], name: "index_patient_permissions_on_status"
  end

  create_table "patient_records", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.bigint "account_id"
    t.string "code"
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.integer "civil_status"
    t.integer "age"
    t.string "email"
    t.string "msisdn"
    t.string "address_line_1"
    t.string "address_line_2"
    t.string "state"
    t.string "city"
    t.string "zipcode"
    t.string "country_code", limit: 3
    t.string "citizenship"
    t.date "birth_date"
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.vector "embedding", limit: 1024
    t.tsvector "tsv_name"
    t.index ["account_id"], name: "index_patient_records_on_account_id"
    t.index ["birth_date"], name: "index_patient_records_on_birth_date"
    t.index ["code"], name: "index_patient_records_on_code", unique: true
    t.index ["created_at"], name: "index_patient_records_on_created_at"
    t.index ["email"], name: "index_patient_records_on_email"
    t.index ["embedding"], name: "index_patient_records_on_embedding", opclass: :vector_cosine_ops, using: :ivfflat
    t.index ["msisdn"], name: "index_patient_records_on_msisdn"
    t.index ["tsv_name"], name: "index_patient_records_on_tsv_name", using: :gin
    t.index ["updated_at"], name: "index_patient_records_on_updated_at"
  end

  create_table "practitioner_accounts", force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.integer "civil_status"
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
    t.jsonb "features"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["confirmation_token"], name: "index_practitioner_accounts_on_confirmation_token", unique: true
    t.index ["email"], name: "index_practitioner_accounts_on_email", unique: true
    t.index ["reset_password_token"], name: "index_practitioner_accounts_on_reset_password_token", unique: true
    t.index ["unlock_token"], name: "index_practitioner_accounts_on_unlock_token", unique: true
  end

  create_table "practitioner_organizations", force: :cascade do |t|
    t.string "name"
    t.text "summary"
    t.text "details"
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "practitioner_records", force: :cascade do |t|
    t.bigint "organization_id"
    t.bigint "account_id"
    t.integer "role"
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.integer "civil_status"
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

  create_table "provider_profiles", force: :cascade do |t|
    t.bigint "account_id"
    t.integer "status", default: 0, null: false
    t.bigint "roles", default: 0, null: false
    t.string "code"
    t.string "name"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "name_prefix"
    t.string "name_suffix"
    t.integer "gender"
    t.date "birth_date"
    t.string "locale", default: "en"
    t.string "timezone", default: "Asia/Manila"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.vector "embedding", limit: 1024
    t.tsvector "tsv_name"
    t.integer "commission_modifier", default: 0, null: false
    t.integer "daily_guarantee_minimum_cents", default: 50000, null: false
    t.string "daily_guarantee_minimum_currency", default: "PHP", null: false
    t.index ["account_id"], name: "index_provider_profiles_on_account_id"
    t.index ["code"], name: "index_provider_profiles_on_code", unique: true
    t.index ["embedding"], name: "index_provider_profiles_on_embedding", opclass: :vector_cosine_ops, using: :ivfflat
    t.index ["id", "name"], name: "provider_profiles_search_idx", using: :bm25, with: { key_field: "id" }
    t.index ["roles"], name: "index_provider_profiles_on_roles"
    t.index ["status"], name: "index_provider_profiles_on_status"
    t.index ["tsv_name"], name: "index_provider_profiles_on_tsv_name", using: :gin
  end

  create_table "re_act_tasks", force: :cascade do |t|
    t.bigint "account_id", null: false
    t.bigint "root_chat_id", null: false
    t.string "label", null: false
    t.integer "status", default: 0, null: false
    t.integer "position"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_re_act_tasks_on_account_id"
    t.index ["root_chat_id"], name: "index_re_act_tasks_on_root_chat_id", unique: true
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "assistant_chats", "assistant_ai_models"
  add_foreign_key "assistant_chats", "assistant_chats", column: "parent_id"
  add_foreign_key "assistant_chats", "assistant_tool_calls", column: "spawning_tool_call_id"
  add_foreign_key "assistant_messages", "assistant_ai_models"
  add_foreign_key "assistant_messages", "assistant_chats"
  add_foreign_key "assistant_messages", "assistant_tool_calls"
  add_foreign_key "assistant_tool_calls", "assistant_messages"
  add_foreign_key "commerce_commission_payouts", "commerce_commissions", column: "commission_id"
  add_foreign_key "commerce_commission_payouts", "commerce_invoices", column: "invoice_id"
  add_foreign_key "commerce_commissions", "commerce_invoices", column: "invoice_id"
  add_foreign_key "commerce_order_items", "commerce_orders", column: "order_id"
end
