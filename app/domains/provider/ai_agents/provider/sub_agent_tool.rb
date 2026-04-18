# frozen_string_literal: true

module Provider
  class SubAgentTool < Assistant::BaseTool
    description "#{Provider.t(:term)} records: #{ChatAgent::CAPABILITIES.join("; ")}"

    param :query, desc: "instruction for sub agent #{Provider.t(:term)}", required: true
    param :query_state, desc: "query state: initialise, instruction, reply"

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
