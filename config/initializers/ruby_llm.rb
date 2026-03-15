RubyLLM.configure do |config|
  config.anthropic_api_key = ENV.fetch('ANTHROPIC_API_KEY')
  config.mistral_api_key = ENV.fetch('MISTRAL_API_KEY')

  # config.openai_api_key = ENV['OPENAI_API_KEY'] || Rails.application.credentials.dig(:openai_api_key)
  # config.default_model = "gpt-4.1-nano"

  # Custom model registry class name
  config.model_registry_class = "Assistant::AIModel"

  config.openai_api_base = "http://localhost:8080/v1"
  config.openai_api_key = 'dummy-key'
  config.openai_use_system_role = true

  # config.default_model = 'qwen2.5-14b' # For RubyLLM.chat
  # config.default_embedding_model = 'text-embedding-3-large' # For RubyLLM.embed
  # config.default_image_model = 'dall-e-3' # For RubyLLM.paint
  config.logger = Rails.logger  # Overrides log_file and log_level
end
