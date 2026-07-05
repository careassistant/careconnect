# frozen_string_literal: true

module ReAct
  # The persisted aggregate (spec §5.2) — ReAct's own model object over the
  # shared assistant_chats table. Enum is unprefixed so RunAgent's
  # running!/paused!/halted!/completed!/failed!/closed? call sites match.
  # The §5.1 check constraint and NOT NULL owner are model-level here because
  # Assistant rows in the same table must stay valid (design §3.1).
  class Chat < ApplicationRecord
    self.table_name = "assistant_chats"

    RESUMABLE         = %w[awaiting_confirmation awaiting_input paused blocked].freeze
    TERMINAL_ON_CLOSE = %w[completed failed].freeze
    IN_FLIGHT         = %w[pending running blocked awaiting_confirmation awaiting_input paused].freeze

    acts_as_chat messages: :messages,
      message_class: "ReAct::Message",
      messages_foreign_key: :assistant_chat_id,
      model: :ai_model,
      model_class: "ReAct::AIModel",
      model_foreign_key: :assistant_ai_model_id

    enum :status, Assistant::Chat::STATUSES

    belongs_to :account
    belongs_to :parent, class_name: "ReAct::Chat", optional: true
    belongs_to :spawning_tool_call, class_name: "ReAct::ToolCall", optional: true
    has_many :sub_chats,
      class_name: "ReAct::Chat",
      foreign_key: :parent_id,
      inverse_of: :parent,
      dependent: :destroy

    validates :goal, presence: true
    validate :non_root_requires_spawning_tool_call

    def resumable? = RESUMABLE.include?(status)

    # The unstamped :tool marker row — the pending action awaiting a human:
    # a gate suspension, an ask_user question, or an in-flight delegation.
    def pending_marker = messages.where(role: "tool", tool_success: nil).order(:id).last

    def pending_tool_call = pending_marker&.parent_tool_call

    # Host/user action — terminal archival for the whole parked tree (§5.2).
    def close!
      transaction do
        tree.each { |chat| chat.update!(status: :closed) unless TERMINAL_ON_CLOSE.include?(chat.status) }
      end
    end

    def root = parent ? parent.root : self

    def tree = [self] + sub_chats.flat_map(&:tree)

    # Token total across the tree. ruby_llm 1.14.1 has no cost API, so this
    # is tokens, not money (design §3.3 deviation).
    def tree_cost
      Message.where(assistant_chat_id: tree.map(&:id))
        .sum(Arel.sql("COALESCE(input_tokens, 0) + COALESCE(output_tokens, 0)"))
    end

    private

    def non_root_requires_spawning_tool_call
      return if parent_id.blank? || spawning_tool_call_id.present?

      errors.add(:spawning_tool_call, "is required on non-root chats")
    end
  end
end
