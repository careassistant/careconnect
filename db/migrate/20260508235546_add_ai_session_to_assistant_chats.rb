# frozen_string_literal: true

class AddAISessionToAssistantChats < ActiveRecord::Migration[8.0]
  def change
    add_column :assistant_chats, :ai_session, :jsonb, default: {}, null: false
    add_index  :assistant_chats, :ai_session, using: :gin
  end
end
