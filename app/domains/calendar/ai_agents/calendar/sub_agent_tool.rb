# frozen_string_literal: true

module Calendar
  class SubAgentTool < Assistant::BaseTool
    description "Queue and appointments: #{ChatAgent::CAPABILITIES.join("; ")}"

    param :query, desc: "instruction for sub agent appointments", required: true
    param :query_state,
      desc: "query state: use 'initialise' to start a new sub-agent session " \
            "(clears prior context); use 'reply' for all subsequent turns " \
            "forwarding messages to the same sub-agent.",
      required: true

    # with_params cache_control: { type: 'ephemeral' }

    def execute(query:, query_state:)
      reset_sub_agent! if query_state == "initialise"
      handle_terminal_halt(sub_agent.ask(query))
    rescue StandardError => e
      reset_sub_agent!
      halt({tool: name, error: e.message}.to_json)
    end

    def find_sub_agent(&)
      agent = ChatAgent.find_or_create_by!(parent: @chat, account: @chat.account)
      if agent.previously_new_record?
        append_available_providers_instructions(
          agent: agent
        )
      end
      agent.tap(&)
    end

    def append_available_providers_instructions(agent: nil)
      agent ||= sub_agent
      agent.with_instructions(
        available_providers,
        append: true
      )
    end

    def available_providers
      providers = Provider.available_today
      {
        available_providers: providers.map(&:to_string_hash_chat)
      }.to_toon
    end
  end
end
