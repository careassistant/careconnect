# frozen_string_literal: true

class CreateAssistantMessages < ActiveRecord::Migration[8.0]
  def change
    create_table :assistant_messages do |t|
      t.string :role, null: false
      t.string :status, null: true, default: nil
      t.text :content
      t.json :content_raw
      t.text :thinking_text
      t.text :thinking_signature
      t.integer :thinking_tokens
      t.integer :input_tokens
      t.integer :output_tokens
      t.integer :cached_tokens
      t.integer :cache_creation_tokens
      t.timestamps
    end

    add_index :assistant_messages, :status, where: "status IS NOT NULL" rescue nil
    add_index :assistant_messages, :role
    add_index :assistant_messages, :created_at # use this for pagination and id as tie breaker
  end
end
