# frozen_string_literal: true

module Assistant
  class BaseTool < RubyLLM::Tool
    RESULT_LIMIT = 20

    class Response < RubyLLM::Schema
      string :status, description: "Sub Agent task status: idle, need feedback, waiting confirmation, done"
      string :message, description: "Sub Agent Response"
    end

    def initialize(chat:)
      @chat = chat
    end

    def sub_agent
      @sub_agent ||= find_sub_agent do |agent|
        agent.with_schema(Response)
        agent.with_instructions(<<~PROMPT, replace: true)
          #{agent.agent_instructions}
          When a tool returns data, pass the result directly in your message without rephrasing.

          Always report the status of your task in every response:
          - "idle" — no task is in progress.
          - "need feedback" — you need more information from the user.
          - "waiting confirmation" — all data collected, asking user to confirm (yes/no).
          - "done" — task completed. Include a full table of the record created, updated, or found.
        PROMPT
      end
    end

    def reset_sub_agent!
      return if @sub_agent.blank?
      @sub_agent.status_closed!
      @sub_agent = nil
    end
  end
end
