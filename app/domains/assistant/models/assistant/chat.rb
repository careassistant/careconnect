# frozen_string_literal: true

module Assistant
  class Chat < ApplicationRecord
    acts_as_chat messages: :assistant_messages,
      message_class: "Assistant::Message",
      messages_foreign_key: :assistant_chat_id,
      model: :assistant_ai_model,
      model_class: "Assistant::AIModel",
      model_foreign_key: :assistant_ai_model_id

    CONTEXT_WINDOW    = 40 # recent messages sent to inference
    COMPACT_THRESHOLD = 100 # trigger compaction when exceeded
    COMPACT_MODEL     = "mistral-small-latest"
    COMPACT_PROVIDER  = :mistral

    enum :status, {open: 0, active: 1, closed: 2, error: 3}, prefix: true

    belongs_to :account, inverse_of: :chats, optional: true
    belongs_to :parent, class_name: "Assistant::Chat", optional: true
    has_many :children, class_name: "Assistant::Chat", foreign_key: :parent_id, inverse_of: :parent, dependent: :destroy do
      def messages
        Message.where(assistant_chat_id: ids).reorder(created_at: :asc, id: :asc)
      end
    end

    # Add scopes
    scope :recent, -> { order(updated_at: :desc, id: :desc) }
    scope :parent, -> { where(parent: nil) }
    scope :with_responses, -> { joins(:messages).where(messages: {role: "assistant"}).distinct }

    def agent_instructions
      return nil if agent.blank?

      if agent.constantize.instructions.respond_to?(:call)
        agent.constantize.instructions.call
      else
        agent.constantize.instructions
      end
    end

    def all_messages
      ids = children.ids + [id]
      Message.where(assistant_chat_id: ids)
        .includes(:assistant_chat, :assistant_tool_calls)
        .reorder(created_at: :asc, id: :asc)
    end

    def all_tool_calls
      ToolCall.where(assistant_message: all_messages)
        .includes(assistant_message: [ :assistant_chat ])
        .reorder(created_at: :asc, id: :asc)
    end

    def all_messages_and_tool_calls

      all_messages.map do |m|
        # content = [m.content, m.content_raw].compact.first
        # begin
        #   json = JSON.parse(content)
        #   content = [json['status'], json['message']].join('> ')
        # rescue
        #   # content = [m.content, m.content_raw].compact.join("\n")
        #   content = m.send(:extract_content)
        # end
        [
          m.id,
          m.assistant_chat.parent? ? nil : :SUBAGENT,
          m.assistant_chat.agent.constantize,
          m.role.to_sym,
          m.send(:extract_content), # content,
          m.assistant_tool_calls
           .map { |t| ['tool_call', t.name, t.arguments] }
        ].flatten.select(&:present?)
      end
    end

    def compact_needed?
      assistant_messages.where.not(role: %w[system app summary]).count > COMPACT_THRESHOLD
    end

    def compact!
      conversation = assistant_messages.where.not(role: %w[system app summary]).order(:id).to_a
      return if conversation.size <= CONTEXT_WINDOW

      boundary     = find_context_boundary(conversation)
      old_messages = conversation[0...boundary]
      return if old_messages.empty?

      prior   = assistant_messages.where(role: :summary).order(:id).last
      summary = generate_summary(old_messages, previous_summary: prior&.content)
      assistant_messages.create!(role: :summary, content: summary)
    end

    def parent?
      parent.blank?
    end

    def idle_chat?(since: 24.hours.ago)
      last_at = assistant_messages.by('assistant').maximum(:created_at)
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
  end
end
