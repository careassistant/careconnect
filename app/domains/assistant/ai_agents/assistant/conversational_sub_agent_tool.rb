# frozen_string_literal: true

module Assistant
  class ConversationalSubAgentTool < BaseTool
    description "Greetings, casual conversation, and operational briefings with analysis. " \
                "Trigger keywords: summary, report, status, overview, dashboard, who is available today. " \
                "Capabilities: #{ConversationalAgent::CAPABILITIES.join("; ")}"

    param :query, desc: "instruction for conversational sub agent", required: true
    param :query_state, desc: "query state: initialise, instruction, reply"

    def execute(query:, query_state:)
      reset_sub_agent! if query_state == "initialise"
      response = sub_agent.ask(query)
      halt(response.content.to_json)
    rescue => e
      reset_sub_agent!
      halt({tool: name, error: e.message}.to_json)
    end

    def find_sub_agent(&)
      ConversationalAgent.find_or_create_by!(parent: @chat, account: @chat.account).tap(&)
    end
  end
end
