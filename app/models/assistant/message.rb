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

  belongs_to :account, optional: true

  has_many_attached :attachments

  before_create :inherit_account_from_chat

  # Add scopes
  scope :recent, -> { order(created_at: :desc, id: :desc) }
  scope :after, -> (date) { where(created_at: date..) }
  scope :assistant_user_conversations, -> { where(role: %[user assistant]) }

  private

  def inherit_account_from_chat
    self.account_id ||= assistant_chat&.account_id
  end

  # Workaround: ruby_llm stores schema (structured output) responses as Hash in
  # content_raw. On replay, Content::Raw passes the Hash directly into the API
  # payload, but Mistral expects content to be a string. Serialize it back to JSON.
  def extract_content
    if has_attribute?(:content_raw) && content_raw.is_a?(Hash)
      return content_raw.to_json
    end

    super
  end
end
