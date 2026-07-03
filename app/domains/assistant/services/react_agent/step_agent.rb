# frozen_string_literal: true

module Assistant
  class ReactAgent
    # The reasoning LLM behind the loop. A persisted Chat record (child of the
    # staff chat) so every think step survives as message rows. No tools are
    # attached — ReactAgent executes actions itself and feeds observations back.
    class StepAgent < RubyLLM::Agent
      include BaseAgent

      chat_model Chat
      temperature 0.2

      model MODEL, provider: PROVIDER, assume_model_exists: true

      schema StepSchema

      instructions do
        Prompt.build
      end
    end
  end
end
