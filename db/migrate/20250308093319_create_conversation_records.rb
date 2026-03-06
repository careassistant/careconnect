# frozen_string_literal: true

class CreateConversationRecords < ActiveRecord::Migration[8.0]
  def change
    enable_extension "vector"
    create_table :conversation_records do |t|
      t.belongs_to :owner, polymorphic: true
      t.belongs_to :channel, polymorphic: true
      t.belongs_to :recipient, polymorphic: true

      t.integer :status, index: true
      t.string :state

      t.text :summary

      t.datetime :archived_at
      t.datetime :last_message_at

      t.vector :embedding, limit: 1024 # dimensions

      t.timestamps

      t.index :created_at
      t.index :last_message_at
      t.index :archived_at
    end
  end
end
