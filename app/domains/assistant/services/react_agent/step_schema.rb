# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Structured output keeps every field required (Mistral json_schema mode
    # rejects optionals) — the prompt instructs "" where not applicable.
    class StepSchema < RubyLLM::Schema
      string :thought, description: "Your reasoning about what to do next"
      string :action,
        enum: ReactAgent.actions,
        description: "The tool to call next, or final_answer when done"
      string :action_input,
        description: 'Tool arguments as a JSON object string, e.g. {"query": "Bob"}. Empty string for final_answer.'
      string :answer,
        description: "The reply to the staff member. Empty string unless action is final_answer."
    end
  end
end
