# frozen_string_literal: true

RubyLLM.configure do |config|
  config.anthropic_api_key = ENV.fetch("ANTHROPIC_API_KEY")
  config.mistral_api_key   = ENV.fetch("MISTRAL_API_KEY")
  config.deepseek_api_key  = ENV.fetch("DEEPSEEK_API_KEY")

  # config.openai_api_key = ENV['OPENAI_API_KEY'] || Rails.application.credentials.dig(:openai_api_key)
  # config.default_model = "gpt-4.1-nano"
  # config.default_model = "mistral-large-latest"

  # Custom model registry class name
  config.model_registry_class = "Assistant::AIModel"

  config.openai_api_base        = "http://localhost:8080/v1"
  config.openai_api_key         = "dummy-key"
  config.openai_use_system_role = true

  # config.default_model = 'qwen2.5-14b' # For RubyLLM.chat
  # config.default_embedding_model = 'text-embedding-3-large' # For RubyLLM.embed
  config.default_image_model = 'dall-e-3' # For RubyLLM.paint
  config.logger = Rails.logger  # Overrides log_file and log_level
  # config.log_file = Rails.root.join('log/deepseek.log') # $stdout
  # config.log_level = :debug  # :debug, :info, :warn
end

# RubyLLM::Providers::Mistral.class_eval do
#   def assume_models_exist? = true
# end

# DeepSeek cannot handle tools and response_format simultaneously — when both are present
# it ignores tool_calls and returns the "function call" as JSON content (finish_reason: "stop").
# Strip response_format when tools are active; downgrade json_schema → json_object otherwise
# since DeepSeek doesn't support json_schema structured output.
RubyLLM::Providers::DeepSeek.class_eval do
  private

  def render_payload(messages, tools:, **options)
    payload = super(messages, tools:, **options)
    if tools.any?
      payload.delete(:response_format)
    elsif payload.dig(:response_format, :type) == "json_schema"
      payload[:response_format] = { type: "json_object" }
    end
    payload
  end
end
