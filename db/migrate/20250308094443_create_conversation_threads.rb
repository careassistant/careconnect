# frozen_string_literal: true

class CreateConversationThreads < ActiveRecord::Migration[8.0]
  def change
    create_table :conversation_threads do |t|
      t.belongs_to :record
      t.belongs_to :author, polymorphic: true
      t.belongs_to :recipient, polymorphic: true

      t.string :message_identifier, index: true # email message id

      t.integer :status, index: true
      t.integer :role, index: true
      t.string :subject
      t.text :body
      t.text :llm_message_dump

      t.datetime :received_at
      t.datetime :sent_at
      t.datetime :read_at
      t.datetime :unsent_at
      t.datetime :removed_at

      t.timestamps

      t.index :created_at
      t.index :sent_at
    end
  end
end
