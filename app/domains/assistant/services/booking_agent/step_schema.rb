# frozen_string_literal: true

module Assistant
  class BookingAgent
    # Structured output for BookingAgent's own reasoning loop — a distinct
    # schema from ReactAgent::StepSchema, whose `enum:` is hardcoded to the
    # root's own action list (see react_agent/step_schema.rb).
    class StepSchema < RubyLLM::Schema
      string :thought, description: "Your reasoning about what to do next"
      string :action,
        enum: BookingAgent.actions,
        description: "The tool to call next, or final_answer when done"
      string :action_input,
        description: 'Tool arguments as a JSON object string, e.g. {"customer_code": "CABC1"}. ' \
                     "Empty string for final_answer."
      string :answer,
        description: "The reply to the staff member. Empty string unless action is final_answer."
    end
  end
end
