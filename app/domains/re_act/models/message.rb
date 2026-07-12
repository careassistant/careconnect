# frozen_string_literal: true

module ReAct
  # Minimal acts_as_message wiring over assistant_messages. None of
  # Assistant::Message's broadcast/compaction behavior belongs here.
  class Message < ApplicationRecord
    self.table_name = "assistant_messages"

    # Host-transcript-only annotations (confirmation prompts, human decisions)
    # that must render as normal role: assistant/user turns but never reach
    # the model — see Chat#order_messages_for_llm and
    # Infrastructure::Persistence::TrajectoryProjection::SKIPPED_ROLES.
    TAGGED_KINDS = %w[confirmation decision].freeze

    acts_as_message chat: :chat,
      chat_class: "ReAct::Chat",
      chat_foreign_key: :assistant_chat_id,
      tool_calls: :tool_calls,
      tool_call_class: "ReAct::ToolCall",
      tool_calls_foreign_key: :assistant_message_id,
      model: :ai_model,
      model_class: "ReAct::AIModel",
      model_foreign_key: :assistant_ai_model_id

    # acts_as_message derives parent_tool_call's FK from the association name
    # ("tool_call_id"), which doesn't match our column — same workaround as
    # Assistant::Message.
    belongs_to :parent_tool_call,
      class_name: "ReAct::ToolCall",
      foreign_key: :assistant_tool_call_id,
      optional: true

    alias_attribute :tool_call_id, :assistant_tool_call_id

    before_create :assign_chat_account, :assign_chat_status
    scope :by, ->(role) { where(role:) }
    scope :untagged, -> { where(kind: nil) }
    scope :without_tool_calls, -> { where.missing(:tool_calls) }

    def assign_chat_account
      self.account_id = chat&.account_id
    end

    def assign_chat_status
      self.status = chat&.status
    end
  end
end
