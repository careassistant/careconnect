# frozen_string_literal: true

module ReAct
  module Agents
    # The minimal Phase 3 registry (design §4.6): chats.agent stores an
    # actual class name; the class answers .config with an AgentConfig.
    # Phase 4's definitions DSL builds on this same convention. Failures
    # here raise — a mis-tagged chat is a bug, not model feedback.
    class Resolver
      def agent_config_for(chat)
        chat.agent.constantize.config
      end
    end
  end
end
