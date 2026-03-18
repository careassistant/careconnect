# frozen_string_literal: true

class AddStatusAssistantChat < ActiveRecord::Migration[8.0]
  def change
    add_column :assistant_chats, :status, :integer, default: 0
    add_index :assistant_chats, :status
  end
end
