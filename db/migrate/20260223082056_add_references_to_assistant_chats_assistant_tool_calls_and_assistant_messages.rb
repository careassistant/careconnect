# frozen_string_literal: true

class AddReferencesToAssistantChatsAssistantToolCallsAndAssistantMessages < ActiveRecord::Migration[8.0]
  def change
    add_reference :assistant_chats, :assistant_ai_model, foreign_key: true
    add_reference :assistant_tool_calls, :assistant_message, null: false, foreign_key: true
    add_reference :assistant_messages, :assistant_chat, null: false, foreign_key: true
    add_reference :assistant_messages, :assistant_ai_model, foreign_key: true
    add_reference :assistant_messages, :assistant_tool_call, foreign_key: true
  end
end
