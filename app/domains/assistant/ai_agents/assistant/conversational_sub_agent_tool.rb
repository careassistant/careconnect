# frozen_string_literal: true

module Assistant
  class ConversationalSubAgentTool < BaseTool
    description "Greetings, casual conversation, and operational briefings with analysis. " \
                "Trigger keywords: summary, report, status, overview, dashboard, who is available today. " \
                "Capabilities: #{ConversationalAgent::CAPABILITIES.join("; ")}"

    param :query, desc: "instruction for conversational sub agent", required: true
    param :query_state, desc: "query state: initialise, instruction, reply"

    class SubAgentResponse < RubyLLM::Schema
      string :status,
        description: "Sub agent task status: idle, need feedback, waiting confirmation, unfullfilled, done"
      string :message, description: "Sub agent Response"
    end

    def execute(query:, query_state:)
      reset_sub_agent! if query_state == "initialise"
      response = sub_agent.ask(query)
      if response.is_a?(RubyLLM::Tool::Halt)
        response.content  # already structured SubAgentResponse JSON from the tool
      else
        response.content.to_json
      end
    rescue => e
      reset_sub_agent!
      halt({tool: name, error: e.message}.to_json)
    end

    def find_sub_agent(&)
      ConversationalAgent.find_or_create_by!(
        parent: @chat,
        account: @chat.account
      ).tap(&)
    end

    def reset_sub_agent!
      return if @sub_agent.blank? || !@sub_agent.idle_chat?(since: 30.minutes.ago)

      @sub_agent.status_closed!
      @sub_agent = nil
    end

    def sub_agent_schema_response
      SubAgentResponse
    end
  end
end
