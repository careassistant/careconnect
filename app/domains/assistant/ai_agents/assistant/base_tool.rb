# frozen_string_literal: true

module Assistant
  class BaseTool < RubyLLM::Tool
    RESULT_LIMIT = 20

    with_params cache_control: { type: 'ephemeral' }

    class SubAgentResponse < RubyLLM::Schema
      string :status, description: "Sub agent task status: idle, need feedback, waiting confirmation, unfullfilled, done"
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
        prompt = 
        agent.with_schema(sub_agent_schema_response)
        agent.with_instructions(<<~PROMPT, replace: true)
          #{agent.agent_instructions}
          When a tool returns data, include it in your message without rephrasing.

          Always report the status of your task in every response:
          - "idle" — no task is in progress.
          - "need feedback" — you need more information from the user.
          - "waiting confirmation" — all data collected, asking user to confirm (yes/no).
          - "done" — task completed. Include the data returned by tools.

          CRITICAL: When your status is "done" or "unfullfilled", your response is final.
          Do NOT make any further tool calls after setting either of these statuses.
        PROMPT
      end
    end

    def reset_sub_agent!
      return if @sub_agent.blank?

      @sub_agent.status_closed!
      @sub_agent = nil
    end

    def sub_agent_schema_response
      SubAgentResponse
    end
  end
end
