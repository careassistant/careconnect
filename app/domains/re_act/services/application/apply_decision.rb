# frozen_string_literal: true

require "timeout"

module ReAct
  module Application
    # Applies a human decision to the pending chat (spec §7.3, design §4.2).
    # Three verbs — approve / deny / answer — all ending in a marker-row
    # stamp: the existing unstamped :tool message is updated in place, never
    # duplicated; once stamped it becomes the Observation on the next
    # projection, resolving the pending Action.
    class ApplyDecision
      include Dry::Monads[:result]

      APPROVE = "approve"
      EXPIRE  = "__expired__"

      def call(chat:, decision:, config:, run_at:)
        marker = chat.pending_marker
        return Failure[:invalid_decision, "no pending action on chat #{chat.id}"] unless marker

        case chat.status.to_s
        when "awaiting_input" then answer(marker, decision, config)
        when "awaiting_confirmation" then confirm(chat, marker, decision, config, run_at)
        else Failure[:invalid_decision, "chat #{chat.id} is #{chat.status} — nothing to decide"]
        end
      end

      # Used by RunAgent's descent to record a completed/failed delegation.
      def stamp_pending(chat, content:, success:)
        marker = chat.pending_marker
        return Failure[:invalid_decision, "no pending action on chat #{chat.id}"] unless marker

        stamp(marker, content, success)
      end

      private

      # The sweep's __expired__ decision is not a real user answer — stamp it
      # distinguishably (tool_success: false) so the model doesn't proceed on
      # a fabricated "answer" (finding: EXPIRE x awaiting_input).
      def answer(marker, decision, config)
        return stamp(marker, expired_answer_text(config), false) if decision == EXPIRE

        stamp(marker, decision.to_s, true)
      end

      def expired_answer_text(config)
        "no user answer — question expired after #{ttl_text(config)} — treat as unanswered and proceed accordingly"
      end

      def confirm(chat, marker, decision, config, run_at)
        return approve(chat, marker, config, run_at) if decision == APPROVE

        deny(marker, decision, config)
      end

      # Execute the persisted pending ToolCall with FROZEN args — the model
      # is never re-invoked between approval and execution (spec §9.2).
      # Authorization is re-checked here: a permission revoked while the
      # tree was parked still blocks (spec v2.2).
      def approve(chat, marker, config, run_at)
        tool_call = marker.parent_tool_call
        port      = config.tools.find { |candidate| candidate.name == tool_call.name }
        return stamp(marker, "unknown tool '#{tool_call.name}'", false) unless port

        context = context_for(chat, tool_call, run_at)
        return stamp(marker, "not authorized for tool '#{tool_call.name}'", false) unless port.allowed?(context)

        execute(marker, port, context, tool_call, config)
      end

      def execute(marker, port, context, tool_call, config)
        result = run_port(port, context, tool_call, config)
        case result
        in Success(Domain::RunOutcome::Suspended => outcome) then Success(outcome)
        in Success(payload) then stamp(marker, payload.is_a?(String) ? payload : payload.to_json, true)
        in Failure[_, message] then stamp(marker, message.to_s, false)
        end
      rescue Timeout::Error
        stamp(marker, "tool '#{tool_call.name}' timed out after #{config.policy.step_timeout}s", false)
      end

      # Delegations run un-timed: a child run legitimately outlasts one tool-call
      # budget and carries its own max_steps/breaker guards — mirrors the
      # adapter's execute_port exemption (design §3.3).
      def run_port(port, context, tool_call, config)
        return port.call(context:, **tool_call.arguments.symbolize_keys) if port.delegation?

        Timeout.timeout(config.policy.step_timeout) { port.call(context:, **tool_call.arguments.symbolize_keys) }
      end

      def deny(marker, decision, config)
        tool_call = marker.parent_tool_call
        stamp(marker, denial_text(tool_call, decision, config), false)
      end

      def denial_text(tool_call, decision, config)
        if decision == EXPIRE
          return "approval expired after #{ttl_text(config)} — treat as denied and proceed accordingly"
        end

        base = "User denied: #{tool_call.name}(#{tool_call.arguments.to_json})"
        decision.to_s == "deny" ? base : "#{base} — #{decision}"
      end

      def ttl_text(config)
        ActiveSupport::Duration.build(config.policy.confirmation_ttl).inspect
      end

      def context_for(chat, tool_call, run_at)
        Domain::Ports::ToolContext.new(
          chat:,
          user: chat.account,
          agent_name: chat.agent.to_s,
          depth: chat.depth,
          tool_call:,
          run_at:
        )
      end

      def stamp(marker, content, success)
        marker.update!(content:, tool_success: success)
        Success()
      end
    end
  end
end
