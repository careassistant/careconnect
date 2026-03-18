# frozen_string_literal: true

class AddAgentAndParentToAssistantChats < ActiveRecord::Migration[8.0]
  def change
    add_column :assistant_chats, :agent, :text
    add_index :assistant_chats, :agent
    add_reference :assistant_chats, :parent, null: true, foreign_key: {to_table: :assistant_chats}, index: true
  end
end
