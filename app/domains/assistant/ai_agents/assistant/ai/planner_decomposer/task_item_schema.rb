# frozen_string_literal: true

module Assistant
  module AI
    # LLM service: break a multi-intent message into an ordered task list
    # with pre-extracted params per task. The Planner consumes the output
    # and runs each task via the agent's advance_with_params entry point.
    module PlannerDecomposer
      class TaskItemSchema < RubyLLM::Schema
        string :agent,
          description: "Intent name. Must be one of the supported v2 intents.",
          required: true
        string :customer_name,  required: false
        string :customer_code,  required: false
        string :full_name,      required: false
        string :contact_number, required: false
        string :email,          required: false
        array  :service_names,  required: false do
          string :service
        end
        string :provider_name,  required: false
        string :attribute,      required: false
        string :value,          required: false
        string :item_name,      required: false
        string :item_kind,      required: false
        string :quantity,       required: false
        string :order_id,       required: false
        string :session_code,   required: false
      end
    end
  end
end
