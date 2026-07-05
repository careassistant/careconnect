# frozen_string_literal: true

module Assistant
  class Chat < ApplicationRecord
    acts_as_chat messages: :messages,
      message_class: "Assistant::Message",
      messages_foreign_key: :assistant_chat_id,
      model: :ai_model,
      model_class: "Assistant::AIModel",
      model_foreign_key: :assistant_ai_model_id

    CONTEXT_WINDOW    = 40 # recent messages sent to inference
    COMPACT_THRESHOLD = 100 # trigger compaction when exceeded
    COMPACT_MODEL     = "mistral-small-latest"
    COMPACT_PROVIDER  = :mistral

    # Shared with ReAct::Chat (same table — ReAct v2 Phase 3 design §3.2).
    # Both models build their enum from this superset so neither can read an
    # unmapped integer. 0–3 are Assistant's own; 4–12 are the ReAct §5.2
    # states (inert here); :closed is shared by both domains.
    STATUSES = {
      open: 0,
      active: 1,
      closed: 2,
      error: 3,
      pending: 4,
      running: 5,
      blocked: 6,
      awaiting_confirmation: 7,
      awaiting_input: 8,
      paused: 9,
      completed: 10,
      failed: 11,
      halted: 12
    }.freeze

    enum :status, STATUSES, prefix: true

    belongs_to :account, inverse_of: :chats, optional: true
    belongs_to :parent, class_name: "Assistant::Chat", optional: true
    has_many :children,
      class_name: "Assistant::Chat",
      foreign_key: :parent_id,
      inverse_of: :parent,
      dependent: :destroy do
      def messages
        Message.where(assistant_chat_id: ids).reorder(created_at: :asc, id: :asc)
      end
    end

    # Add scopes
    scope :recent, -> { order(updated_at: :desc, id: :desc) }
    scope :parent, -> { where(parent: nil) }
    scope :with_responses, -> { joins(:messages).where(messages: {role: "assistant"}).distinct }

    after_commit :close_children_chats, if: [:status_closed?]

    def agent_instructions
      return nil if agent.blank?

      if agent.constantize.instructions.respond_to?(:call)
        agent.constantize.instructions.call
      else
        agent.constantize.instructions
      end
    end

    def all_messages(start_message: nil)
      ids   = children.ids + [id]
      scope = Message.where(assistant_chat_id: ids)
        .includes(:chat, :tool_calls)
        .reorder(created_at: :asc, id: :asc)
      scope = scope.where(id: start_message.id...) if start_message&.id.present?
      scope
    end

    def all_tool_calls
      ToolCall.where(message: all_messages)
        .includes(message: [:chat])
        .reorder(created_at: :asc, id: :asc)
    end

    def last_user_message
      messages.by(:user).last
    end

    def last_assistant_message
      messages.by(:assistant).last
    end

    def all_messages_and_tool_calls(from_last_user_message: true)
      all_messages(start_message: (from_last_user_message ? last_user_message : nil)).map do |m|
        content = begin
          JSON.parse(m.send(:extract_content))
        rescue
          m.send(:extract_content)
        end
        # begin
        #   json = JSON.parse(content)
        #   content = [json['status'], json['message']].join('> ')
        # rescue
        #   # content = [m.content, m.content_raw].compact.join("\n")
        #   content = m.send(:extract_content)
        # end
        [
          m.id,
          m.chat.parent? ? nil : :SUBAGENT,
          m.chat.agent,
          m.role.to_sym,
          content,
          m.tool_calls
            .map { |t| ["tool_call", t.name, t.arguments] }
        ].flatten.select(&:present?)
      end
    end

    def compact_needed?
      messages.where.not(role: %w[system app summary]).count > COMPACT_THRESHOLD
    end

    def compact!
      conversation = messages.where.not(role: %w[system app summary]).order(:id).to_a
      return if conversation.size <= CONTEXT_WINDOW

      boundary     = find_context_boundary(conversation)
      old_messages = conversation[0...boundary]
      return if old_messages.empty?

      prior   = messages.where(role: :summary).order(:id).last
      summary = generate_summary(old_messages, previous_summary: prior&.content)
      messages.create!(role: :summary, content: summary)
    end

    def parent?
      parent.blank?
    end

    def idle_chat?(since: 24.hours.ago)
      last_at = messages.by("assistant").maximum(:created_at)
      last_at.nil? || last_at < since
    end

    private

    # NOTE: Override ruby_llm's method to apply a sliding window.
    # Keeps all system messages + last CONTEXT_WINDOW non-system messages.
    # Injects latest conversation summary if available.
    # Cuts at a user-message boundary to preserve tool call/result pairs.
    def order_messages_for_llm(messages)
      partitioned     = messages.group_by { |msg| msg.role.to_s }
      system_msgs     = partitioned.fetch("system", [])
      non_system_msgs = messages.reject { |msg| msg.role.to_s.in?(%w[system app summary]) }

      latest_summary = partitioned.fetch("summary", []).last
      if latest_summary
        summary_msg = Message.new(role: :system, content: "[Prior conversation summary]\n#{latest_summary.content}")
        system_msgs << summary_msg
      end

      system_msgs + apply_context_limit(non_system_msgs)
    end

    def apply_context_limit(messages)
      return messages if messages.size <= CONTEXT_WINDOW

      messages[find_context_boundary(messages)..]
    end

    # NOTE: Find the nearest user message boundary at or after the cut point
    # to avoid splitting a tool call/result exchange
    def find_context_boundary(messages)
      boundary = messages.size - CONTEXT_WINDOW
      messages.index { |m| messages.index(m) >= boundary && m.role.to_s == "user" } || boundary
    end

    def generate_summary(messages, previous_summary: nil)
      transcript = messages.filter_map do |m|
        next if m.role.to_s == "tool"

        "#{m.role}: #{m.content&.truncate(500)}"
      end.join("\n")

      prompt   = build_summary_prompt(transcript, previous_summary:)
      llm_chat = RubyLLM.chat(model: COMPACT_MODEL, provider: COMPACT_PROVIDER, assume_model_exists: true)
      llm_chat.ask(prompt).content
    end

    def build_summary_prompt(transcript, previous_summary: nil)
      if previous_summary.present?
        <<~PROMPT
          You have a previous conversation summary and new messages to incorporate.
          Create a single updated summary that combines both.
          Preserve: entity names, codes/IDs, key decisions, task outcomes, and current state.
          Be concise. Use bullet points.

          Previous summary:
          #{previous_summary}

          New messages:
          #{transcript}
        PROMPT
      else
        <<~PROMPT
          Summarize the following conversation into a concise context summary.
          Preserve: entity names, codes/IDs, key decisions, task outcomes, and current state.
          Be concise. Use bullet points.

          Conversation:
          #{transcript}
        PROMPT
      end
    end

    def close_children_chats
      children.status_open.find_each(&:status_closed!)
    end
  end
end
