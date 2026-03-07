# frozen_string_literal: true

module Assistant
  class BaseAgent < RubyLLM::Agent
    chat_model Chat
    model "mistral-medium-2505", provider: :mistral, assume_model_exists: true
    temperature 0
  end
end
