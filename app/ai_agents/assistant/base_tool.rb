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
      @agent ||= find_sub_agent do |agent|
        agent.with_schema(Response)
        agent.with_instructions(<<~PROMPT.squish, replace: true)
          #{agent.agent_instructions}
          Always report the status of your task in every response:
          - "idle" when no task is in progress.
          - "need feedback" when you still need the user to provide missing information (e.g. a name, date, or other field).
            Expects a free-form answer with the requested data.
          - "waiting confirmation" when all required information has been collected and you are presenting
            a summary for the user to review. Expects only a yes or no answer to proceed.
          - "done" when the task is fully completed.
        PROMPT
      end
    end
  end
end
