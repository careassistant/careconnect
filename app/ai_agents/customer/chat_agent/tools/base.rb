# frozen_string_literal: true

module Customer::ChatAgent::Tools
  class Base < RubyLLM::Tool
    def initialize(chat:)
      @chat = chat
    end
  end
end
