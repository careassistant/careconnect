RubyLLM.configure do |config|
  # config.openai_api_key = ENV['OPENAI_API_KEY'] || Rails.application.credentials.dig(:openai_api_key)
  config.mistral_api_key = ENV.fetch('MISTRAL_API_KEY')
  # config.default_model = "gpt-4.1-nano"

  # Custom model registry class name
  config.model_registry_class = "Assistant::AIModel"
end
