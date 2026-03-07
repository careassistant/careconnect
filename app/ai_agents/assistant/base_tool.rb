# frozen_string_literal: true

module Assistant
  class BaseTool < RubyLLM::Tool
    RESULT_LIMIT = 20
    def initialize(chat:)
      @chat = chat
    end
  end
end
