# frozen_string_literal: true
module AI
  module Tools
    class ScheduleTool
      extend Langchain::ToolDefinition

      define_function :lookup_schedule, description: "Shows the opening hours and upcoming unavailable dates" do
        property :user_id, type: "string", description: "user id", required: true
      end

      def lookup_schedule(user_id:)
        # assistant.add_messages(messages: [last_message, prompt].compact)
        # assistant.run!
        assistant.add_message_and_run! content: last_message
        assistant.messages.last.content
      end

    end
  end
end
