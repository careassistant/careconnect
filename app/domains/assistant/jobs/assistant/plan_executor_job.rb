# app/domains/assistant/jobs/assistant/plan_executor_job.rb
# frozen_string_literal: true

module Assistant
  class PlanExecutorJob < BaseJob
    def perform(plan_id)
      plan = ExecutionPlan.find(plan_id)
      PlanExecutor.new(plan).run
    end
  end
end
