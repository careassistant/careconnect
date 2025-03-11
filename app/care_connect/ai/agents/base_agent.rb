# frozen_string_literal: true
module AI
  module Agents
    class PractitionerSchedulerAgent < ApplicationBase

      def llm
        @llm ||= Langchain::LLM::OpenAI.new(api_key: ENV["OPENAI_API_KEY"], default_options: { chat_model: "gpt-4o-mini" })
      end

      def assistant
        @assistant ||= Langchain::Assistant.new(
          instructions: instructions,
          llm: llm,
          parallel_tool_calls: false,
          tools: Array(tools),
        )
      end

      def tools
        []
      end
    end
  end
end
