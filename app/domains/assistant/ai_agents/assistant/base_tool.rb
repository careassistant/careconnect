# frozen_string_literal: true

module Assistant
  class BaseTool < RubyLLM::Tool
    with_params cache_control: { type: 'ephemeral' }

    SUBAGENT_PROMPT = <<~PROMPT
      When a tool returns data, include it in your message without rephrasing.

      Always report the status of your task in every response:
      - "idle" — no task is in progress.
      - "need feedback" — you need more information from the user.
      - "waiting confirmation" — all data collected, asking user to confirm (yes/no).
      - "unfulfilled" - task failed.
      - "done" — task completed. Include the data returned by tools.

      CRITICAL: When your status is "done", "unfulfilled", or "idle", your response is final.
      Do NOT make any further tool calls after setting any of these statuses.
    PROMPT

    class SubAgentResponse < RubyLLM::Schema
      string :status, description: "Sub agent task status: idle, need feedback, waiting confirmation, unfulfilled, done"
      string :message, description: "Sub agent Response"
      object :data, description: "Sub agent Structured data returned by tools", required: false do
        string :type, description: "record type e.g. customer, provider, event, queue"
        string :toon, description: "TOON (Tabular Object-Oriented Notation) string"
      end
    end

    def initialize(chat:)
      @chat = chat
    end

    def sub_agent
      @sub_agent ||= find_sub_agent do |agent|
        agent.with_schema(sub_agent_schema_response)
        if agent.previously_new_record?
          agent.with_instructions(
            SUBAGENT_PROMPT,
            append: true
          )
        end
      end
    end

    def reset_sub_agent? = true

    def reset_sub_agent!
      return if @sub_agent.blank? || !reset_sub_agent?

      @sub_agent.status_closed!
      @sub_agent = nil
    end

    def sub_agent_schema_response
      SubAgentResponse
    end

    # NOTE: Inject-then-halt pattern for terminal SubAgentTools (see doc/adr/0011).
    #
    # Two problems this solves:
    #   1. Infinite loop — returning a plain string causes ChatAI's handle_tool_calls to call
    #      complete again. Mistral-small simultaneously generates a schema response AND a new tool
    #      call in the same forward pass, re-entering the same tool indefinitely. halt() stops
    #      this by returning Tool::Halt, causing handle_tool_calls to exit early.
    #
    #   2. Silent halt — halt() saves content as a :tool message (not :assistant), so
    #      after_commit :broadcast_to_account never fires and the user sees nothing.
    #      Injecting via @chat.add_message(role: :assistant) before halting triggers the
    #      broadcast directly, without needing another complete cycle.
    #
    # Use in SubAgentTools that are always the terminal step in a turn (Calendar, Commerce,
    # Conversational). Do NOT use in intermediate tools (Customer, Provider) that chain to Calendar.
    # Non-standard success aliases that DeepSeek/Mistral-small emit instead of "done".
    STATUS_ALIASES = { "fulfilled" => "done", "success" => "done", "completed" => "done" }.freeze

    def handle_terminal_halt(response)
      content = response.is_a?(RubyLLM::Tool::Halt) ? response.content : response.content.to_json

      parsed = begin
        JSON.parse(content)
      rescue
        {}
      end

      if (canonical = STATUS_ALIASES[parsed["status"]])
        parsed["status"] = canonical
        content = parsed.to_json
      end

      if %w[done unfulfilled idle].include?(parsed["status"])
        @chat.add_message(role: :assistant, content: parsed["message"].presence || content, content_raw: parsed)
        halt(content)
      else
        content
      end
    end
  end
end
