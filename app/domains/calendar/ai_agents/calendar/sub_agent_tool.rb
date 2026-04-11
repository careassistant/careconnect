# frozen_string_literal: true

module Calendar
  class SubAgentTool < Assistant::BaseTool
    description "Queue and appointments: #{ChatAgent::CAPABILITIES.join("; ")}"

    param :query, desc: "instruction for sub agent appointments", required: true
    param :query_state, desc: "query state: initialise, instruction, reply"

    # with_params cache_control: { type: 'ephemeral' }

    def execute(query:, query_state:)
      reset_sub_agent! if query_state == "initialise"
      response = sub_agent.ask(query)
      content  = response.is_a?(RubyLLM::Tool::Halt) ? response.content : response.content.to_json

      parsed = begin
        JSON.parse(content)
      rescue
        {}
      end

      if %w[done unfullfilled].include?(parsed["status"])
        @chat.add_message(role: :assistant, content: parsed["message"].presence || content)
        halt(content)
      else
        content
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
