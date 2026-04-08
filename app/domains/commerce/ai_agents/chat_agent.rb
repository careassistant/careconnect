# frozen_string_literal: true

module Commerce
  class ChatAgent < Assistant::BaseAgent
    include Tools

    CAPABILITIES = [].freeze

    apply_env_llm_provider(mistral: "mistral-small-latest")

    instructions <<~PROMPT
      #{TOON_PROMPT}
    PROMPT
  end
end
