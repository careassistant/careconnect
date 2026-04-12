# frozen_string_literal: true

module Assistant
  class Message < ApplicationRecord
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
    scope :chronological, -> { order(created_at: :asc, id: :asc) }
    scope :created, -> (date) { where(created_at: date) }
    scope :assistant_user_conversations, -> { where(role: %w[user assistant]) }
    scope :parent_chat, -> { joins(:assistant_chat).where(assistant_chat: { parent_id: nil }) }
    scope :by, -> (role) { where(role:) }
    scope :with_statuses, -> (statuses) { where(status: statuses) }

    before_save  :assign_message_status
    after_commit :broadcast_to_account, if: [:assistant?, :text_present?, :parent_chat?]
    after_create :broadcast_to_account, if: [:user?, :text_present?, :parent_chat?]

    def broadcast_to_account
      return if @broadcasted

      @broadcasted = true
      ChatChannel.broadcast_to(account, message_record)
    end

    def message_record
      Jbuilder.new do |json|
        json.thinking false if assistant?
        json.reply do
          json.extract!(self, :id, :role, :created_at)
          json.content content.presence || content_raw
          json.text resolve_text
          json.time (created_at.to_f * 1000).to_i
        end
      end.attributes!.with_indifferent_access
    end

    def resolve_text
      content.present? ? content : content_raw&.fetch('message', '')
    end

    def text_present?
      resolve_text.present?
    end

    def user_or_assistant?
      role.in?(%w[user assistant])
    end

    def assistant?
      role == 'assistant'
    end

    def user?
      role == 'user'
    end

    def parent_chat?
      assistant_chat.parent?
    end

    private

    def inherit_account_from_chat
      self.account_id ||= assistant_chat&.account_id
    end

    # NOTE: Workaround > ruby_llm stores schema (structured output) responses as Hash in
    # content_raw. On replay, Content::Raw passes the Hash directly into the API
    # payload, but Mistral expects content to be a string. Serialize it back to JSON.
    def extract_content
      if has_attribute?(:content_raw) && content_raw.is_a?(Hash)
        return content_raw.to_json
      end

      super
    end

    def assign_message_status
      self.status = resolve_status_from(content_raw).presence || resolve_status_from(content)
    end

    def resolve_status_from(source)
      return source.fetch('status', nil) if source.is_a?(Hash)

      resolve_status_from(
        begin
          JSON.parse(source)
        rescue
          {}
        end
      )
    end
  end
end
