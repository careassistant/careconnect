# frozen_string_literal: true

module Assistant
  class Chat < ApplicationRecord
    acts_as_chat messages: :assistant_messages,
      message_class: "Assistant::Message",
      messages_foreign_key: :assistant_chat_id,
      model: :assistant_ai_model,
      model_class: "Assistant::AIModel",
      model_foreign_key: :assistant_ai_model_id

    CONTEXT_LIMIT = 100 # max non-system messages sent to inference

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

    private

    # Override ruby_llm's method to apply a sliding window.
    # Keeps all system messages + last CONTEXT_LIMIT non-system messages.
    # Cuts at a user-message boundary to preserve tool call/result pairs.
    def order_messages_for_llm(messages)
      messages = messages.reject { |msg| msg.role.to_s == "app" }
      system_messages, non_system_messages = messages.partition { |msg| msg.role.to_s == "system" }
      system_messages + apply_context_limit(non_system_messages)
    end

    def apply_context_limit(messages)
      return messages if messages.size <= CONTEXT_LIMIT

      # Find the nearest user message boundary at or after the cut point
      # to avoid splitting a tool call/result exchange
      offset = messages.size - CONTEXT_LIMIT
      offset = messages.index { |m| messages.index(m) >= offset && m.role.to_s == "user" } || offset

      messages[offset..]
    end
  end
end
