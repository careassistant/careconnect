# frozen_string_literal: true

module Customer
  # Returns a plain string (no terminal halt) so the orchestrator can chain
  # a subsequent sub-agent call after this one. The terminal halt pattern
  # (used by Calendar/Commerce/Conversational) is intentionally NOT applied
  # here. Do NOT add `handle_terminal_halt` without revisiting the
  # orchestrator's routing rules — Customer SubAgent results often need to
  # flow into a Calendar call within the same turn (Customer → Calendar).
  class SubAgentTool < Assistant::BaseTool
    description "#{Customer.t(:term)} records: #{ChatAgent::CAPABILITIES.join("; ")}"

    param :query, desc: "instruction for sub agent #{Customer.t(:term)}", required: true
    param :query_state,
      desc: "query state: use 'initialise' to start a new sub-agent session " \
            "(clears prior context); use 'reply' for all subsequent turns " \
            "forwarding messages to the same sub-agent.",
      required: true

    # with_params cache_control: { type: 'ephemeral' }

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
      ChatAgent.find_or_create_by!(parent: @chat, account: @chat.account).tap(&)
    end
  end
end
