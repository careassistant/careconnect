# frozen_string_literal: true

module Assistant
  module AI
    # LLM service: break a multi-intent message into an ordered task list
    # with pre-extracted params per task. The Planner consumes the output
    # and runs each task via the agent's advance_with_params entry point.
    module PlannerDecomposer
      class PlanSchema < RubyLLM::Schema
        array :tasks,
          description: "Ordered list of tasks to perform.",
          required: true,
          of: TaskItemSchema
      end
    end
  end
end
