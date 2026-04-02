class Assistant::AIModel < ApplicationRecord
  acts_as_model chats: :assistant_chats,
    chat_class: 'Assistant::Chat',
    chats_foreign_key: :assistant_ai_model_id
end
