# frozen_string_literal: true

module Assistant
  module ChatAI::Tools
    extend ActiveSupport::Concern

    included do
      tools do
        [
          PlannerTool.new(chat: chat),
          RetryPlanTool.new(chat: chat),
          ConversationalSubAgentTool.new(chat: chat),
          Provider::SubAgentTool.new(chat: chat),
          Customer::SubAgentTool.new(chat: chat),
          Calendar::SubAgentTool.new(chat: chat),
          Commerce::SubAgentTool.new(chat: chat)
        ]
      end
    end
  end
end
