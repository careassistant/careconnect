# frozen_string_literal: true

class ApplicationAgent < ApplicationBase
  RESULT_LIMIT                 = 20
  NEIGHBOR_DISTANCE_TOLERENACE = 0.20

  def llm
    # @llm ||= Langchain::LLM::OpenAI.new(
    #   api_key: ENV.fetch("OPENAI_API_KEY"),
    #   default_options: {chat_model: "gpt-4o-mini"}
    # )
    # NOTE: langchainrb assistant doesn't support awsbedrock
    # @llm ||= Langchain::LLM::AwsBedrock.new(
    #   default_options: {}
    # )

    Langchain.logger.level = Logger::DEBUG

    @llm ||= Langchain::LLM::Ollama.new(default_options: {
      # chat_model: "mistral:latest",
      # completion_model: "mistral:latest",
      # embedding_model: "mistral:latest"
    })
  end

  def assistant
    @assistant ||= Langchain::Assistant.new(
      instructions: instructions,
      llm: llm,
      parallel_tool_calls: false,
      tools: Array(tools)
    )
  end

  def tools
    []
  end
end
