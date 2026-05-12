# frozen_string_literal: true

module Assistant
  module AI
    # Single seam for v2 to emit user-visible assistant messages.
    # Delegates to ruby_llm's acts_as_message DSL on Assistant::Chat.
    # Assistant::Message#after_commit :broadcast_to_account fans the
    # message out via ChatChannel — see ADR 0011.
    module Broadcaster
      def self.assistant(chat, content)
        chat.add_message(role: :assistant, content: content)
      end
    end
  end
end
