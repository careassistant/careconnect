module LLMChat
  def ask(message)
    raise "define let(:chat)" if chat.blank?
    @reply = chat.ask(message)
    return unless output_replies?
    Rails.logger.info { ['', message, ''].join("\n") }

    output = [ "\n#{@reply.content}" ]
    if @reply.content['message'].present?
      content = JSON.parse(@reply.content) rescue @reply.content
      output = [
        "\n#{content['message']}\n",
        "> #{content['status']}"
      ]
    end
    Rails.logger.info { output.join("\n") }
  end

  def reply = @reply

  def json_reply = JSON.parse(reply.content)

  def chat_all_messages_and_tool_calls
    # messages = chat.all_messages.pluck(:id, :created_at, :role, :content, :content_raw).map(&:compact)
    # tool_calls = chat.all_tool_calls.pluck(:id, :created_at, :name, :arguments)
    # (messages + tool_calls).sort_by { |r| [ r.second.to_f, r.first ] }
    chat.all_messages_and_tool_calls
  end

  def output_replies?
    @output_replies ||= begin
                          RSpec.current_example.metadata.dig(:vcr, :tag) == :rerecord \
                            || ENV.fetch('RERECORD_CASSETTES', '0') == '1'
                        end
  end

  # def llm_provider_log_context
  #   logfile = Rails.root.join("log/#{ENV.fetch("LLM_PROVIDER", "MISTRAL").downcase}.log")
  #   File.open(logfile, 'w') { |file| file.truncate(0) }
  #
  #   RubyLLM.context do |config|
  #     config.logger = nil
  #     config.log_file = logfile
  #     config.log_level = :debug
  #   end
  # end

  def env_llm_provider(provider)
    yield if ENV.fetch("LLM_PROVIDER", "MISTRAL") == provider.to_s
  end
end

RSpec.configure do |config|
  config.include LLMChat, type: :llm_chat
  # config.before(:each, type: :llm_chat) do |example|
  #   label = [
  #     example.metadata[:described_class].name.underscore.parameterize,
  #     [
  #       example.description.underscore,
  #       example.metadata[:scoped_id].parameterize
  #     ].join('_')
  #   ]
  #   VCR.insert_cassette label.join("/"), match_requests_on: %i[method uri]
  # end
  #
  # config.after(:each, type: :llm_chat) do
  #   VCR.eject_cassette
  # end
end
