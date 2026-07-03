# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Generic delegation routing behind the DELEGATES registry — see
    # docs/assistant/react-agent-feature.md §11.
    #
    # Only message/status/error go back into the reasoning trail as the
    # Observation; options/charts are tracked here and surface once on the
    # turn's final envelope (they'd be noise in the trail).
    #
    # Shared instance state (owned here, read by ReactAgent#finalize):
    #   @delegate_options, @delegate_charts
    module Delegation
      extend ActiveSupport::Concern

      MAX_DEPTH_MESSAGE = "Delegation limit reached — answer with your own tools."

      def delegate?(step)
        self.class.delegates.key?(step.action.to_sym)
      end

      def delegate(step)
        klass = self.class.delegates.fetch(step.action.to_sym)
        return delegate_to_agent(klass, step) if klass <= ReactAgent

        remember_delegate_extras(klass.new(chat: chat).call(step.action_input))
      end

      def remember_delegate_extras(result)
        @delegate_options = result[:options] if result[:options].present?
        @delegate_charts  = result[:charts] if result[:charts].present?

        result.slice(:message, :status, :error).compact
      end

      # Recursive agent delegate: a nested ReactAgent on its own persisted
      # child chat (which the delegate's own step chat then nests under).
      # Its reply is a full envelope, string-keyed (parsed JSON). A
      # confirmation-status reply is returned as-is (raw, string-keyed) so
      # ReactAgent#drive's bubble check (see #delegate_confirmation?) can
      # recognize it — remember_agent_extras would otherwise squash it into
      # the symbol-keyed Observation shape before that check ever runs.
      def delegate_to_agent(klass, step)
        return {error: :max_depth_reached, message: MAX_DEPTH_MESSAGE} if depth >= MAX_DEPTH

        reply = delegate_agent(klass).delegate_call(delegate_query(step))
        return reply if delegate_confirmation?(reply)

        remember_agent_extras(reply)
      end

      def delegate_agent(klass)
        klass.new(chat: delegate_chat_for(klass), depth: depth + 1, root_chat: root_chat)
      end

      # Resolve-or-create, keyed by the delegate's class name — the same
      # reuse-for-continuity pattern as StepChat, one container per
      # delegate. The container never #asks; it holds the parent↔delegate
      # dialogue, the delegate's ai_session, and its StepAgent child.
      #
      # RubyLLM's before_save callback resolves a default model on any Chat
      # that doesn't have one — a real catalog/network lookup unless told
      # otherwise. This chat never asks anything itself, so the model is
      # never used, but it still must be told to skip that lookup, the same
      # way StepAgent's own `model MODEL, provider: PROVIDER,
      # assume_model_exists: true` declaration does.
      def delegate_chat_for(klass)
        chat.children.status_open.find_by(agent: klass.name) ||
          chat.children.create!(agent: klass.name, account: chat.account) do |delegate_chat|
            delegate_chat.assume_model_exists = true
            delegate_chat.model               = ReactAgent::MODEL
            delegate_chat.provider            = ReactAgent::PROVIDER
          end
      end

      def delegate_query(step)
        input = step.action_input
        input.is_a?(Hash) ? input["query"].to_s : input.to_s
      end

      # Symbol-keyed, matching every other Observation shape (tool results,
      # self-contained delegate results) — FailureBreaker's
      # record_step_failure checks observation.key?(:error), so a
      # string-keyed hash here would silently defeat the breaker for
      # repeated agent-delegate failures.
      def remember_agent_extras(reply)
        @delegate_options = reply["options"] if reply["options"].present?
        @delegate_charts  = reply["charts"] if reply["charts"].present?

        {message: reply["message"], status: reply["status"], error: reply["error"]}.compact
      end

      # Agent-delegate replies are string-keyed (parsed JSON); tool
      # observations and self-contained delegate results are symbol-keyed,
      # so they can never false-positive here.
      def delegate_confirmation?(reply)
        reply.is_a?(Hash) && reply["status"] == "confirmation"
      end

      # The delegate asked staff something (its confirm gate or its
      # disambiguation guard). Persist WHICH delegate awaits the answer —
      # the same one-turn-sticky react_confirm slot the parent's own gate
      # uses — and end the turn with the delegate's envelope. See
      # Confirmation#resolve_delegate_pending for the answer routing.
      def bubble_delegate_confirmation(name, reply)
        chat.update!(ai_session: {"awaiting" => Confirmation::AWAITING, "react" => {"delegate" => name.to_s}})

        envelope(:confirmation, reply["message"], options: reply["options"])
      end

      # Drop every open agent-delegate container (cascades to their step
      # chats) — used when staff abandon a bubbled ask mid-flight.
      def close_delegate_chats!
        names = self.class.delegates.values.select { |klass| klass <= ReactAgent }.map(&:name)
        chat.children.status_open.where(agent: names).find_each(&:status_closed!)
      end
    end
  end
end
