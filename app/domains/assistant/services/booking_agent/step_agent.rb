# frozen_string_literal: true

module Assistant
  class BookingAgent
    class StepAgent < RubyLLM::Agent
      include BaseAgent

      chat_model Chat
      temperature 0.2

      model ReactAgent::MODEL, provider: ReactAgent::PROVIDER, assume_model_exists: true

      schema StepSchema

      instructions do
        Prompt.build
      end
    end
  end
end
