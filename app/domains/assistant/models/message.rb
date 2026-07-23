# frozen_string_literal: true

module Assistant
  class Message < ApplicationRecord
    acts_as_message chat: :chat,
      chat_class: 'Assistant::Chat',
      chat_foreign_key: :assistant_chat_id,
      tool_calls: :tool_calls,
      tool_call_class: 'Assistant::ToolCall',
      tool_calls_foreign_key: :assistant_message_id,
      model: :ai_model,
      model_class: 'Assistant::AIModel',
      model_foreign_key: :assistant_ai_model_id

    # NOTE: acts_as_message auto-derives parent_tool_call's FK from the
    # tool_calls association name (here -> "tool_call_id"), which doesn't
    # match our column (assistant_tool_call_id). Redeclare to override.
    belongs_to :parent_tool_call,
      class_name: 'Assistant::ToolCall',
      foreign_key: :assistant_tool_call_id,
      optional: true

    belongs_to :account, optional: true

    has_many_attached :attachments

    before_create :inherit_account_from_chat

    # Add scopes
    scope :chronological, -> { order(created_at: :asc, id: :asc) }
    scope :created, -> (date) { where(created_at: date) }
    scope :assistant_user_conversations, -> { where(role: %w[user assistant]) }
    scope :parent_chat, -> { joins(:chat).where(chat: { parent_id: nil }) }
    scope :by, -> (role) { where(role:) }
    scope :with_statuses, -> (statuses) { where(status: statuses) }
    scope :exclude_statuses, -> (statuses) { where.not(status: statuses).or(where(status: nil)) }
    scope :without_tool_calls, -> { where.missing(:tool_calls) }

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
          json.content reply_content
          json.text resolve_text.presence
          json.time (created_at.to_f * 1000).to_i
        end
      end.attributes!.with_indifferent_access
    end

    def not_ephemeral?
      status.to_s != 'ephemeral'
    end

    def resolve_text
      @resolve_text ||= [
        fetch_content('message').compact.last, # NOTE: prioritize value in content
        fetch_content('charts').compact.flatten.filter_map { |m| m["title"] if m.is_a?(Hash) }.join(" ").presence,
        content,
        content_raw&.to_s
      ].compact.first&.gsub("", "\n")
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

    def system?
      role == 'system'
    end

    def parent_chat?
      chat.parent?
    end

    def fetch_content(key)
      [
        resolve_content_from(content_raw, fetch: key),
        resolve_content_from(content, fetch: key)
      ]
    end

    def hash_content(value)
      JSON.parse(value.to_s)
    rescue JSON::ParserError
      value
    end

    def options
      hash_content(content.presence || content_raw).fetch('options', [])
    end

    private

    def inherit_account_from_chat
      self.account_id ||= chat&.account_id
    end

    # `content.presence || content_raw` picks whichever is present — fine for
    # the old fully-structured shape (blank prose content_raw wins), but a
    # ReAct root reply always HAS prose in `content` (no output_schema) with
    # any reply extras (charts, the open task list, the reminder) stashed
    # additively into content_raw by ReAct::ChatJob#persist_reply_extras!
    # (a different AR class over this SAME assistant_messages row). Return that
    # hash rather than let the prose branch hide it — old-system messages have
    # blank content, so this never fires for them.
    def reply_content
      base = hash_content(content.presence || content_raw)
      return base unless content.present? && content_raw.is_a?(Hash) &&
        content_raw.keys.intersect?(%w[charts tasks reminder])

      content_raw
    end

    # NOTE: Workaround > ruby_llm stores schema (structured output) responses as Hash in
    # content_raw. On replay, Content::Raw passes the Hash directly into the API
    # payload, but Mistral expects content to be a string. Serialize it back to JSON.
    def extract_content
      if has_attribute?(:content_raw) && content_raw.is_a?(Hash)
        return content_raw.to_json
      end

      transient_system_messages? ? resolve_transient_system_messages : super
    end

    def resolve_transient_system_messages
      transient_system_messages.filter_map do |prompt|
        if TransientSystemMessage.respond_to?(prompt) && TransientSystemMessage.send(prompt).present?
          [prompt, TransientSystemMessage.send(prompt.to_sym)]
        end
      end.to_h.to_json
    end

    def transient_system_messages?
      system? && transient_system_messages.present?
    end

    def transient_system_messages
      json = JSON.parse(content.to_s)
      json['transient_system_messages'].present? ? json['transient_system_messages'] : nil
    rescue JSON::ParserError
      nil
    end

    def assign_message_status
      self.status = fetch_content('status').compact.first # NOTE: prioritize value in content_raw
    end

    def resolve_content_from(source, fetch:)
      return source.fetch(fetch, nil) if source.is_a?(Hash)

      parsed = begin
                 JSON.parse(source)
               rescue
                 {}
               end

      resolve_content_from(parsed, fetch:)
    end
  end
end
