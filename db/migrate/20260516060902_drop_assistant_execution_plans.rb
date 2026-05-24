# frozen_string_literal: true

class DropAssistantExecutionPlans < ActiveRecord::Migration[8.0]
  def change
    drop_table :assistant_execution_plans do |t|
      t.bigint :chat_id, null: false
      t.bigint :account_id, null: false
      t.integer :status, default: 0, null: false
      t.jsonb :steps, default: [], null: false
      t.datetime :created_at, null: false
      t.datetime :updated_at, null: false

      t.index %i[account_id], name: "index_assistant_execution_plans_on_account_id"
      t.index %i[chat_id status], name: "index_assistant_execution_plans_on_chat_id_and_status"
      t.index %i[chat_id], name: "index_assistant_execution_plans_on_chat_id"
      t.index %i[status], name: "index_assistant_execution_plans_on_status"
    end
  end
end
