# frozen_string_literal: true

module Commerce
  class ChatAgent < Assistant::BaseAgent
    include Tools

    CAPABILITIES = [
    ].freeze

    # model "mistral-large-latest", provider: :mistral, assume_model_exists: true

    instructions <<~PROMPT
      #{TOON_PROMPT}
    PROMPT
  end
end
