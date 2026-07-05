# frozen_string_literal: true

module Assistant
  class ReactAgent
    module Delegates
      # A delegate is a sub-agent the ReAct loop can hand a step to — the
      # standard "sub-agent as tool" pattern behind the ReactAgent::DELEGATES
      # registry (see docs/assistant/react-agent-feature.md §11). Two kinds
      # of registry entry exist:
      #
      #   Delegates::Base subclasses — self-contained: one #call runs their
      #     own internal loop and returns a finished reply (Desk). They
      #     bypass the confirm gate, so they MUST NOT write.
      #   ReactAgent subclasses — recursive agent delegates with their own
      #     toolbox/prompt, entered via #delegate_call (see Delegation).
      #
      # Contract per Base subclass:
      #   DESCRIPTION — frozen heredoc; becomes the "### <name>" prompt
      #     section (include an "Arguments:" line).
      #   ELICITATION — optional frozen heredoc; a worked few-shot example,
      #     surfaced via .elicitation (nil-safe — not every delegate needs one).
      #   #call(action_input) — returns a Hash with :message and :status
      #     (+ optional :error, read by FailureBreaker). Any other key is
      #     opaque passback data, merged onto the turn's final envelope
      #     untouched — see Delegation::RESERVED_KEYS.
      #
      # Delegates run OUTSIDE act's write transaction — they drive their own
      # LLM calls; never hold a DB savepoint across one.
      class Base
        def self.description = self::DESCRIPTION
        def self.elicitation = const_defined?(:ELICITATION) ? self::ELICITATION : nil

        attr_reader :chat

        def initialize(chat:)
          @chat = chat
        end

        def call(_action_input)
          raise NotImplementedError, "#{self.class.name} must implement #call"
        end

        private

        def query_from(action_input)
          action_input.is_a?(Hash) ? action_input["query"].to_s : action_input.to_s
        end
      end
    end
  end
end
