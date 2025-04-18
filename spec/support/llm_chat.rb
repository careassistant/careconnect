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
