# frozen_string_literal: true

module Commerce
  class SubAgentTool < Assistant::BaseTool
    description "Order checkout management (only for orders in checking_out status): " \
                "#{ChatAgent::CAPABILITIES.join("; ")}"

    param :query, desc: "instruction for sub agent orders", required: true
    param :query_state,
      desc: "query state: use 'initialise' to start a new sub-agent session " \
            "(clears prior context); use 'reply' for all subsequent turns " \
            "forwarding messages to the same sub-agent.",
      required: true

    def execute(query:, query_state:)
      reset_sub_agent! if query_state == "initialise"
      handle_terminal_halt(sub_agent.ask(query))
    rescue => e
      reset_sub_agent!
      halt({tool: name, error: e.message}.to_json)
    end

    def find_sub_agent(&)
      ChatAgent.find_or_create_by!(parent: @chat, account: @chat.account).tap(&)
    end
  end
end
