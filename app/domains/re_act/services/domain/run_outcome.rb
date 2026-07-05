# frozen_string_literal: true

module ReAct
  module Domain
    # In-process result ADT (spec §4.6). Suspensions are Success — the run did
    # exactly what it was told; aborts are Failure. chats.status is the durable
    # shadow of this ADT.
    module RunOutcome
      class Completed < Dry::Struct
        attribute :chat_id, Types::Strict::Integer
      end

      class Suspended < Dry::Struct
        attribute :chat_id, Types::Strict::Integer
        attribute :reason,
          Types::Strict::Symbol
            .enum(:awaiting_confirmation, :awaiting_input, :paused)
        attribute :pending_chat_id, Types::Strict::Integer.optional.default(nil)
      end
    end
  end
end
