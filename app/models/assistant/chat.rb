# frozen_string_literal: true

module Assistant
  class Chat < ApplicationRecord
    acts_as_chat messages: :assistant_messages,
      message_class: "Assistant::Message",
      messages_foreign_key: :assistant_chat_id,
      model: :assistant_ai_model,
      model_class: "Assistant::AIModel",
      model_foreign_key: :assistant_ai_model_id

    belongs_to :account, inverse_of: :chats, optional: true
    belongs_to :parent, class_name: "Assistant::Chat", optional: true
    has_many :children, class_name: "Assistant::Chat", foreign_key: :parent_id, inverse_of: :parent, dependent: :destroy

    # Add scopes
    scope :recent, -> { order(updated_at: :desc, id: :desc) }
    scope :parent, -> { where(parent: nil) }
    scope :with_responses, -> { joins(:messages).where(messages: { role: 'assistant' }).distinct }

    enum :status, {open: 0, active: 1, closed: 2}, prefix: true

    def agent_instructions
      return nil if agent.blank?
      agent.constantize.instructions
    end

    def all_messages
      ids = children.ids + [id]
      Message.where(assistant_chat_id: ids).reorder(created_at: :asc, id: :asc)
    end

    def all_tool_calls
      ToolCall.where(assistant_message: all_messages).reorder(created_at: :asc, id: :asc)
    end
  end
end
