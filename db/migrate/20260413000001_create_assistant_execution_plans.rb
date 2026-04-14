# frozen_string_literal: true

class CreateAssistantExecutionPlans < ActiveRecord::Migration[7.2]
  def change
    create_table :assistant_execution_plans do |t|
      t.references :chat, null: false, foreign_key: {to_table: :assistant_chats}
      t.references :account, null: false, foreign_key: true
      t.integer :status, null: false, default: 0
      t.jsonb :steps, null: false, default: []
      t.timestamps
    end

    add_index :assistant_execution_plans, :status
    add_index :assistant_execution_plans, %i[chat_id status]
  end
end
