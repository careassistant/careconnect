# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Tools
      # Elicitation (spec §9.3 mechanism, §7.4 cascade): the framework tool
      # behind awaiting_input. The Suspended outcome IS the payload — the
      # adapter's propagate branch parks the chat and leaves the Action
      # pending; the question/options live in the persisted ToolCall args,
      # where the envelope reads them.
      class AskUserTool < Domain::Ports::Tool
        include Dry::Monads[:result]

        SCHEMA = {
          question: {type: :string, description: "The single question to ask the user", required: true},
          options: {type: :array, description: "At most 4 short, mutually exclusive option labels"}
        }.freeze

        def name = "ask_user"

        def elicitation? = true

        def description
          "Ask the human user ONE question when a required detail is missing or the goal " \
            "is ambiguous. The run pauses until they answer."
        end

        def schema = SCHEMA

        # rubocop:disable Lint/UnusedMethodArgument -- question/options live in the persisted ToolCall args
        def call(context:, question:, options: [])
          Success(
            Domain::RunOutcome::Suspended.new(
              chat_id: context.chat.root.id,
              reason: :awaiting_input,
              pending_chat_id: context.chat.id
            )
          )
        end
        # rubocop:enable Lint/UnusedMethodArgument
      end
    end
  end
end
