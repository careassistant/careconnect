# frozen_string_literal: true

module Assistant
  module SessionStore
    module_function

    def pending?(chat)
      chat.children.status_open.exists?(agent: DispatchAgent.name)
    end

    # Legacy no-ops retained so callers don't crash during the transition.
    # Removed entirely once Orchestrator#call2 is deleted (Task 9).
    def set_pending(_chat, **_kwargs)
    end

    def clear_pending(chat)
      chat.children.status_open.where(agent: DispatchAgent.name).find_each(&:status_closed!)
    end
  end
end
