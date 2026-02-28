class Assistant::Message < ApplicationRecord
  acts_as_message chat: :assistant_chat,
    chat_class: 'Assistant::Chat',
    chat_foreign_key: :assistant_chat_id,
    tool_calls: :assistant_tool_calls,
    tool_call_class: 'Assistant::ToolCall',
    tool_calls_foreign_key: :assistant_message_id,
    model: :assistant_ai_model,
    model_class: 'Assistant::AIModel',
    model_foreign_key: :assistant_ai_model_id

  has_many_attached :attachments
end
