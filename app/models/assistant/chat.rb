class Assistant::Chat < ApplicationRecord
  acts_as_chat messages: :assistant_messages,
    message_class: 'Assistant::Message',
    messages_foreign_key: :assistant_chat_id,
    model: :assistant_ai_model,
    model_class: 'Assistant::AIModel',
    model_foreign_key: :assistant_ai_model_id

  belongs_to :account, inverse_of: :chats, optional: true
end
