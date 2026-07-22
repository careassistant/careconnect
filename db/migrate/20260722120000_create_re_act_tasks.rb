# frozen_string_literal: true

class CreateReActTasks < ActiveRecord::Migration[8.0]
  def change
    create_table :re_act_tasks do |t|
      # account is a PUBLIC model (cross-schema) — column only, no FK constraint.
      t.bigint :account_id, null: false, index: true
      # root_chat lives in this tenant's assistant_chats — index, no FK (matches
      # the app's belongs_to convention of index-without-constraint).
      t.references :root_chat, null: false, index: true
      t.string :label, null: false
      t.integer :status, null: false, default: 0
      t.integer :position
      t.timestamps
    end
  end
end
