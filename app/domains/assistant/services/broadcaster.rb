# frozen_string_literal: true

module Assistant
  # Single seam for v3 to emit user-visible assistant messages.
  # Delegates to ruby_llm's acts_as_chat DSL on Assistant::Chat.
  # Assistant::Message#after_commit :broadcast_to_account fans the
  # message out via ChatChannel.
  module Broadcaster
    module_function

    def push(chat, text)
      # chat.add_message(role: :assistant, content: text)
      # ChatChannel.broadcast_to(chat.account, text)
    end
  end
end
