module LLMChat
  def llm_chat(message, echo: true)
    raise "define let(:assistant)" if assistant.blank?

    assistant.add_message_and_run!(content: message)
    response = assistant.messages.last
    if echo
      Rails.logger.info do
        [
          "",
          "-------------------------".yellow,
          response.content.to_s.blue,
          "-------------------------".yellow
        ].join("\n")
      end
    end
  end

  def llm_assistant_response
    index = assistant.messages.rindex { |m| m.role == "assistant" }
    assistant.messages[index].content
  end

  def ask(message)
    raise "define let(:chat)" if chat.blank?
    @reply = chat.ask(message)
    return unless output_replies?
    Rails.logger.info { ['', message, ''].join("\n") }

    output = [ "\n#{@reply.content}" ]
    if @reply.content['message'].present?
      content = @reply.content #JSON.parse(@response.content)
      output = [
        "\n#{content['message']}\n",
        "> #{content['status']}"
      ]
    end
    Rails.logger.info { output.join("\n") }
  end

  def reply = @reply

  def chat_messages_tool_calls
    messages = chat.all_messages.pluck(:id, :created_at, :role, :content, :content_raw).map(&:compact)
    tool_calls = chat.all_tool_calls.pluck(:id, :created_at, :name, :arguments)
    (messages + tool_calls).sort_by { |r| [ r.second.to_f, r.first ] }
  end

  def output_replies?
    @output_replies ||= begin
                          RSpec.current_example.metadata.dig(:vcr, :tag) == :rerecord \
                            || ENV.fetch('RERECORD_CASSETTES', '0') == '1'
                        end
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
