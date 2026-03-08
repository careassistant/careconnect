# frozen_string_literal: true

module Assistant
  class BaseTool < RubyLLM::Tool
    RESULT_LIMIT = 20

    class Response < RubyLLM::Schema
      string :status, description: "Sub Agent task status: idle, need feedback, waiting confirmation, done"
      string :message, description: "Sub Agent Response"
      object :data, description: "Structured data returned by tools", required: false do
        string :type, description: "record type e.g. customer, provider, event, queue"
        array :collection, description: "Each element is one record — an array of {label, value} pairs" do
          array do
            object do
              string :label, description: "field name e.g. Name, Code, Status"
              string :value, description: "field value"
            end
          end
        end
      end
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

          Data object rules:
          - Always populate the data object when a tool returns record data.
          - Set data.type to the record type (e.g. "customer", "provider", "event", "queue", "session").
          - data.collection is an array of arrays. Each inner array represents one record.
          - Each record is an array of {label, value} pairs — one pair per field.
          - Example with 2 records: collection = [[{label:"Name",value:"Juan"},{label:"Code",value:"P-ABC"}],[{label:"Name",value:"Maria"},{label:"Code",value:"P-DEF"}]]
          - Use the exact field names and values from the tool result — do not rename or omit fields.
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
