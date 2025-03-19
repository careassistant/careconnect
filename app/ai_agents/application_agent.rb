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

    @llm ||= Langchain::LLM::Ollama.new(default_options: {
      chat_model: "llama3.2",
      completion_model: "llama3.2",
      embedding_model: "llama3.2"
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
