# frozen_string_literal: true

module ReAct
  module Application
    # THE loop (spec §6.1) — entry for root runs, resume runs, and descent
    # re-entries alike. One iteration = one session heartbeat, then the
    # checkpoints: ① fence+intent, ② budget, ③ run-level breaker, ④/⑤
    # adapter-set suspension statuses.
    class RunAgent
      include Dry::Monads[:result, :do]
      include ReAct::Import["registry",
        "breaker",
        "gate",
        "session_factory",
        "signal_factory",
        "projection",
        "decision_applier"]

      PENDING_STATUSES = %w[awaiting_confirmation awaiting_input paused].freeze
      # Abort reasons that flip the chat's durable status to failed (§5.2).
      FAILURE_REASONS  = %i[llm_error max_steps max_depth circuit_open invalid_state].freeze
      # Hosts that don't want per-turn notifications pass nothing.
      NOOP_LISTENER    = ->(_steps) {}
      private_constant :NOOP_LISTENER

      def call(chat:, run_at:, decision: nil, on_turn: NOOP_LISTENER)
        run(chat, run_at, decision, on_turn).tap do |result|
          mark_failed(chat, result)
        end
      end

      private

      def run(chat, run_at, decision, on_turn)
        config = registry.agent_config_for(chat)
        signal = signal_factory.call(root_chat_id: chat.root.id, run_at: run_at)

        yield ensure_open(chat)                 # closed chats never run — no writes
        # fence CAS (compare-and-swap): atomically read the cached run_at and
        # write mine only if it's not older — see RedisFenceSignal::ACQUIRE_LUA.
        # A stale delivery loses the swap and exits silently right here.
        yield signal.acquire
        yield check_depth(chat, config.policy)

        if decision
          routed = yield route_decision(chat, decision, config, run_at)
          return Success(routed) if routed.is_a?(Domain::RunOutcome::Suspended)
        end

        advance(chat, config, signal, on_turn)
      end

      # One line over Metrics/MethodLength: the loop body IS the spec §6.1
      # checkpoint sequence — splitting it would scatter the ordered gates.
      def advance(chat, config, signal, on_turn) # rubocop:disable Metrics/MethodLength
        chat.running!
        session = session_factory.call(chat, config:, gate:, signal:)
        yield session.first_or_continue
        emit(on_turn, chat)

        loop do # rubocop:disable Metrics/BlockLength -- the spec §6.1 checkpoint sequence, kept whole
          # sleep 3 if Rails.env.development?
          trajectory = projection.from(chat)

          case signal.status                                        # ①
          in :superseded then return exit_superseded(chat)          # NO state writes (§8.2 rule 3)
          in :halt then chat.halted!
                        return Failure[:interrupted, "halted"]
          in :pause then return pause_outcome(chat)
          in :run then nil
          end

          return complete!(chat) if trajectory.finished?

          yield check_budget(trajectory, config.policy)             # ②
          check_result = breaker.check_run(trajectory, config.policy)
          if check_result.failure?
            ActiveSupport::Notifications.instrument(
              "re_act.breaker_trip", chat_id: chat.id, scope: :run, tool_name: nil
            )
          end
          yield check_result                                        # ③

          case chat.reload.status.to_s                              # ④+⑤ set by adapters mid-heartbeat
          in "awaiting_confirmation" | "awaiting_input"
            return suspended(chat, chat.status.to_sym, pending: chat)
          in "blocked"
            return blocked_outcome(chat)
          else nil
          end

          yield session.continue                                    # heartbeat: one more turn
          emit(on_turn, chat)
        end
      end

      # Best-effort per-turn notification for the host (UI progress): the turn's
      # cumulative trajectory steps. A broken listener must never abort a specced
      # run, so failures are reported and swallowed rather than propagated.
      def emit(on_turn, chat)
        on_turn.call(projection.from(chat).steps)
      rescue => e
        Rails.error.report(e)
      end

      def ensure_open(chat)
        chat.root.closed? ? Failure[:closed, "chat #{chat.root.id} is closed"] : Success()
      end

      def check_depth(chat, policy)
        return Success() if chat.depth <= policy.max_depth

        Failure[:max_depth, "depth #{chat.depth} exceeds max_depth #{policy.max_depth}"]
      end

      def check_budget(trajectory, policy)
        return Success() if trajectory.action_count < policy.max_steps

        Failure[:max_steps, "#{trajectory.action_count} actions reached max_steps #{policy.max_steps}"]
      end

      # §7.3 descent, one level per recursion: apply locally at the pending chat;
      # replay the frozen delegation when blocked (AgentTool#find_or_spawn lands
      # on the existing child, and the decision threads down). Success(Suspended)
      # = the tree parked again mid-descent; plain Success = proceed to advance.
      def route_decision(chat, decision, config, run_at)
        case chat.status.to_s
        in "awaiting_confirmation" | "awaiting_input"
          decision_applier.call(chat:, decision:, config:, run_at:)
        in "blocked"
          descend(chat, decision, config, run_at)
        else
          Failure[:invalid_decision, "chat #{chat.id} is #{chat.status} — nothing to decide"]
        end
      end

      def descend(chat, decision, config, run_at)
        tool_call = chat.pending_tool_call
        port      = config.tools.find { |candidate| candidate.name == tool_call&.name }
        return Failure[:invalid_decision, "no pending delegation on chat #{chat.id}"] unless port&.delegation?

        context = descent_context(chat, tool_call, run_at)
        unless port.allowed?(context)
          return decision_applier.stamp_pending(
            chat, content: "not authorized for tool '#{tool_call.name}'", success: false
          )
        end

        case port.call(context:, goal: tool_call.arguments["goal"], decision:)
        in Success(Domain::RunOutcome::Suspended => outcome) then Success(outcome)
        in Success(payload) then decision_applier.stamp_pending(chat, content: payload.to_s, success: true)
        in Failure[_, message] then decision_applier.stamp_pending(chat, content: message.to_s, success: false)
        end
      end

      def descent_context(chat, tool_call, run_at)
        Domain::Ports::ToolContext.new(
          chat:,
          user: chat.account,
          agent_name: chat.agent.to_s,
          depth: chat.depth,
          tool_call:,
          run_at:
        )
      end

      def complete!(chat)
        chat.completed!
        Success(Domain::RunOutcome::Completed.new(chat_id: chat.root.id))
      end

      def suspended(chat, reason, pending: nil)
        Success(
          Domain::RunOutcome::Suspended.new(
            chat_id: chat.root.id, reason:, pending_chat_id: pending&.id
          )
        )
      end

      # The loser writes no state it no longer owns — its Failure is for its
      # own logging only; the successor owns the row.
      def exit_superseded(_chat)
        Failure[:interrupted, EnvelopeBuilder::SUPERSEDED_MESSAGE]
      end

      def pending_descendant(chat)
        chat.tree.find { |candidate| PENDING_STATUSES.include?(candidate.status.to_s) }
      end

      def pause_outcome(chat)
        return blocked_outcome(chat) if chat.reload.status.to_s == "blocked"

        chat.paused!
        suspended(chat, :paused)
      end

      def blocked_outcome(chat)
        pending = pending_descendant(chat)
        unless pending
          return Failure[:invalid_state, "chat #{chat.id} is blocked but no pending descendant was found"]
        end

        suspended(chat, pending.status.to_sym, pending:)
      end

      def mark_failed(chat, result)
        return unless result.respond_to?(:failure?) && result.failure?
        return unless FAILURE_REASONS.include?(result.failure.first)

        chat.failed!
      end
    end
  end
end
