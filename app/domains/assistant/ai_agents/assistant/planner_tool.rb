# app/domains/assistant/ai_agents/assistant/planner_tool.rb
# frozen_string_literal: true

module Assistant
  class PlannerTool < BaseTool
    description "Multi-domain workflow planner. Use when the request requires 3 or more " \
                "independent sub-agent operations across different domains, or a conditional " \
                "multi-step sequence that cannot be expressed as the existing " \
                "queue-by-name workflow (Customer → Calendar)."

    param :query, desc: "The user's full original request", required: true

    def execute(query:)
      plan = PlanBuilder.new(chat: @chat, user_message: query).call
      PlanExecutorJob.perform_later(plan.id)

      message = "Got it — I've broken your request into #{plan.steps.size} steps " \
                "and started working on them. I'll update you as each step completes."
      @chat.add_message(role: :assistant, content: message)
      halt({status: :done, message:}.to_json)
    rescue PlanBuilder::InvalidPlanError => e
      halt({status: :unfullfilled, message: "Could not plan your request: #{e.message}"}.to_json)
    rescue => e
      halt({status: :unfullfilled, message: "Planning error: #{e.message}"}.to_json)
    end
  end
end
