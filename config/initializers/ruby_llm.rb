RubyLLM.configure do |config|
  # Enable debug logging via environment variable
  config.log_level = :debug if ENV['RUBYLLM_DEBUG'] == 'true'

  # Or use Rails logger
  config.logger = Rails.logger  # Overrides log_file and log_level

  # Your custom endpoint
  # config.openai_api_key = ENV['OPENAI_API_KEY']
  # config.openai_api_base = "http://localhost:8080/v1"  # vLLM, LiteLLM, etc.
end

# chat = RubyLLM.chat(model: 'ggml-org/gemma-3-1b-it-GGUF', provider: :openai, assume_model_exists: true)
# response = chat.ask "Explain the concept of 'Convention over Configuration' in Rails."
