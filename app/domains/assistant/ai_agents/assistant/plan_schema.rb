# app/domains/assistant/ai_agents/assistant/plan_schema.rb
# frozen_string_literal: true

module Assistant
  class PlanSchema < RubyLLM::Schema
    array :steps do
      string :id,           description: "Unique step identifier, e.g. step_1, step_2"
      string :domain,       description: "One of: customer, provider, calendar, commerce, conversational"
      string :intent,       description: "Short human-readable description of what this step does"
      string :query,        description: "Full natural language instruction to pass to the domain sub-agent"
      array  :dependencies, description: "List of step ids that must complete before this step runs" do
        string :step_id
      end
    end
  end
end
