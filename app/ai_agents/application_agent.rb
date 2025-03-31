# frozen_string_literal: true

class ApplicationAgent < ApplicationBase
  extend ActiveModel::Translation
  RESULT_LIMIT                 = 20
  NEIGHBOR_DISTANCE_TOLERENACE = 0.20

  def llm
    # @llm ||= llm_openai
    @llm ||= llm_deepseek # INFO: each conversation seems to be slow
    # @llm ||= llm_mistralai

    # NOTE: langchainrb assistant doesn't support awsbedrock
    # @llm ||= Langchain::LLM::AwsBedrock.new(
    #   default_options: {}

    # @llm ||= llm_ollama("ebdm/gemma3-enhanced:12b") # NOTE: currently BEST OPEN SOURCE LLM
    # @llm ||= llm_ollama("llama3.2")
    # @llm ||= llm_ollama("llama3.1:8b")
    # @llm ||= llm_ollama("granite3-dense:8b")

    # WARN: not working for my use cases
    # @llm ||= llm_ollama("granite3-moe:3b")
    # @llm ||= llm_ollama("hermes3:8b")
  end

  def llm_deepseek
    Langchain::LLM::OpenAI.new(
      api_key: ENV.fetch("DEEPSEEK_API_KEY"),
      default_options: {chat_model: "deepseek-chat"},
      llm_options: {
        uri_base: 'https://api.deepseek.com'
      }
    )
  end

  def llm_mistralai
    Langchain::LLM::MistralAI.new(
      api_key: ENV.fetch("MISTRALAI_API_KEY"),
      default_options: {chat_model: "mistral-large-latest"}
    )
  end

  def llm_openai
    Langchain::LLM::OpenAI.new(
      api_key: ENV.fetch("OPENAI_API_KEY"),
      default_options: {chat_model: "gpt-4o-mini"}
    )
  end

  def llm_ollama(model)
    Langchain::LLM::Ollama.new(
      default_options: {
        chat_model: model,
        completion_model: model,
        embedding_model: model
      }
    )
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

  def t(...)
    self.class.human_attribute_name(...)
  end

  def l(...)
    I18n.l(...)
  end
end
