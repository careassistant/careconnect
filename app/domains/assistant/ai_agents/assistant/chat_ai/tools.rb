# frozen_string_literal: true

module Assistant
  module ChatAI::Tools
    extend ActiveSupport::Concern

    included do
      tools do
        [
          PlannerTool.new(chat: chat),
          RetryPlanTool.new(chat: chat),
          ConversationalSubAgentTool.new(chat: chat), # deepseek
          Provider::SubAgentTool.new(chat: chat), # deepseek
          Customer::SubAgentTool.new(chat: chat), # mistral
          Calendar::SubAgentTool.new(chat: chat), # mistral
          Commerce::SubAgentTool.new(chat: chat)  # deepseek
        ]
      end
    end
  end
end
