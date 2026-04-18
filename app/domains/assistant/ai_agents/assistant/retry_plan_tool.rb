# app/domains/assistant/ai_agents/assistant/retry_plan_tool.rb
# frozen_string_literal: true

module Assistant
  class RetryPlanTool < BaseTool
    description "Resume a paused multi-step plan. Use when the user says 'retry', 'continue', " \
                "or 'resume' and there is a paused execution plan for this conversation. " \
                "Also handles 'cancel' to abort a paused plan."

    param :query, desc: "User's retry or cancel instruction", required: true

    def execute(query:)
      plan = ExecutionPlan.where(chat: @chat, status: :paused).order(:created_at).last

      unless plan
        @chat.add_message(role: :assistant, content: "No paused plan found for this conversation.")
        return halt({status: :done, message: "No paused plan."}.to_json)
      end

      if query.downcase.include?("cancel")
        plan.failed!
        message = "Workflow cancelled. #{plan.completed_step_count}/#{plan.steps.size} steps had completed."
        @chat.add_message(role: :assistant, content: message)
        return halt({status: :done, message:}.to_json)
      end

      updated = plan.steps.map do |s|
        s["status"] == "failed" ? s.merge("status" => "pending", "error" => nil) : s
      end
      plan.update!(steps: updated, status: :pending)
      PlanExecutorJob.perform_later(plan.id)

      message = "Retrying from the failed step. I'll update you as each step completes."
      @chat.add_message(role: :assistant, content: message)
      halt({status: :done, message:}.to_json)
    rescue => e
      halt({status: :unfullfilled, message: "Retry error: #{e.message}"}.to_json)
    end
  end
end
