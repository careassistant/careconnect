# frozen_string_literal: true

RubyLLM.configure do |config|
  # config.anthropic_api_key = ENV.fetch("ANTHROPIC_API_KEY")
  config.mistral_api_key   = ENV.fetch("MISTRAL_API_KEY")
  config.deepseek_api_key  = ENV.fetch("DEEPSEEK_API_KEY")

  # config.openai_api_key = ENV['OPENAI_API_KEY'] || Rails.application.credentials.dig(:openai_api_key)
  # config.default_model = "gpt-4.1-nano"
  config.default_model = "mistral-small-latest"

  # Custom model registry class name
  config.model_registry_class = "Assistant::AIModel"

  # config.openai_api_base        = "http://localhost:8080/v1"
  # config.openai_api_key         = "dummy-key"
  # config.openai_use_system_role = true

  # config.default_model = 'qwen2.5-14b' # For RubyLLM.chat
  # config.default_embedding_model = 'text-embedding-3-large' # For RubyLLM.embed
  config.default_image_model = 'dall-e-3' # For RubyLLM.paint
  # config.logger = Rails.logger  # Overrides log_file and log_level

  # NOTE: debugging test env
  # LOG_PROVIDER=mistral RERECORD_CASSETTES=1 rspec './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1:7:2]'
  # LOG_PROVIDER=deepseek RERECORD_CASSETTES=1 rspec './spec/ai_agents/assistant/chat_ai_spec.rb[1:8:1:7:2]'
  if Rails.env.test? && ENV.fetch('RERECORD_CASSETTES', '0').to_s == '1' && ENV.fetch('LOG_PROVIDER', '').present?
    logfile = Rails.root.join("log/#{ENV.fetch('LOG_PROVIDER', 'ruby_llm').downcase}.log")
    File.open(logfile, 'w') { |file| file.truncate(0) }
    config.log_file = logfile
    config.log_level = :debug
  end
end

# RubyLLM::Providers::Mistral.class_eval do
#   def assume_models_exist? = true
# end

# ruby_llm hardcodes faraday.adapter :net_http (one TCP connection per request).
# Swap it for :net_http_persistent so GoodJob workers reuse keep-alive connections
# across consecutive LLM calls, saving the TLS handshake on every turn.
RubyLLM::Connection.prepend(
  Module.new do
    private

    def setup_middleware(faraday)
      faraday.request :multipart
      faraday.request :json
      faraday.response :json
      faraday.adapter :net_http_persistent, pool_size: 5
      faraday.use :llm_errors, provider: @provider
    end
  end
)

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
