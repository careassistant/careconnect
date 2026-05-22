# frozen_string_literal: true

module Assistant
  class OrchestratorAgent < RubyLLM::Agent
    include BaseAgent

    chat_model Chat
    model "deepseek-v4-pro", provider: :deepseek, assume_model_exists: true
    inputs :category, :gate, :pending_summary

    instructions do
      base = Assistant::PromptBuilder::BASE_PROMPT
      if gate == :open && pending_summary.present?
        base + format(Assistant::PromptBuilder::CONFIRMED_NUDGE, summary: pending_summary)
      else
        base
      end
    end

    tools do
      Assistant::ToolRegistry.for(category: category, gate: gate)
    end
  end
end
