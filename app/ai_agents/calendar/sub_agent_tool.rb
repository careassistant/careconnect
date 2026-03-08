# frozen_string_literal: true

module Calendar
  class SubAgentTool < Assistant::BaseTool
    description "Sub Agent queue and appointments"

    param :query, desc: "instruction for sub agent appointments", required: true
    param :query_state, desc: "query state: initialise, instruction, reply"

    def execute(query:, query_state:)
      reset_sub_agent! if query_state == 'initialise'
      response = sub_agent.ask(query)
      response.content.to_json
    rescue => e
      binding.pry if $pry
      { tool: self.name, error: e.message }
    end

    def find_sub_agent(&block)
      ChatAgent.find_or_create_by!(parent: @chat, account: @chat.account).tap(&block)
    end
  end
end
