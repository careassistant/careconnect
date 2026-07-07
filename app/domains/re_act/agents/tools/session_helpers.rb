# frozen_string_literal: true

module ReAct
  module Tools
    # Shared by the queue/session-mutating tools (QueueCustomer, CancelQueuedCustomer,
    # StartQueuedSession, FinishSession, FindActiveSession) — mirrors BookingHelpers'
    # find_booking, one source of truth for the hashid lookup.
    module SessionHelpers
      def find_event(session_code)
        result = Calendar::Event.find_by_hashid(session_code)
        result.is_a?(Array) ? nil : result
      rescue ActiveRecord::RecordNotFound, Hashids::InputError
        nil
      end
    end
  end
end
