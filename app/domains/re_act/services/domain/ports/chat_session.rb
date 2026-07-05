# frozen_string_literal: true

module ReAct
  module Domain
    module Ports
      # The LLM boundary, per persisted chat (spec §4.7).
      class ChatSession
        # ask(goal) on a fresh chat, else complete.
        def first_or_continue = raise NotImplementedError

        # The loop heartbeat: one more turn.
        def continue = raise NotImplementedError
      end
    end
  end
end
