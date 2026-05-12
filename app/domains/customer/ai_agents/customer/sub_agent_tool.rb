# frozen_string_literal: true

module Customer
  # Uses handle_terminal_halt so the orchestrator stops after a terminal status
  # ("done", "unfulfilled", "idle"). Non-standard aliases ("fulfilled", "success")
  # are normalized to "done" in BaseTool before the halt check fires, preventing
  # the infinite-loop where the orchestrator re-invokes this tool indefinitely.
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
      response.is_a?(RubyLLM::Tool::Halt) ? response.content : response.content.to_json
    rescue => e
      reset_sub_agent!
      halt({tool: name, error: e.message}.to_json)
    end

    def find_sub_agent(&)
      ChatAgent.find_or_create_by!(parent: @chat, account: @chat.account).tap(&)
    end
  end
end
