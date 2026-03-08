# frozen_string_literal: true

module Provider
  class SubAgentTool < Assistant::BaseTool
    description "Sub Agent #{Provider.t(:term)} record"

    param :query, desc: "instruction for sub agent #{Provider.t(:term)}", required: true

    def execute(query:)
      binding.pry if $pry
      response = sub_agent.ask(query)
      binding.pry if $pry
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
