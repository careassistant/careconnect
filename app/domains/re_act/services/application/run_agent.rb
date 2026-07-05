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
        "projection"]

      PENDING_STATUSES = %w[awaiting_confirmation awaiting_input].freeze
      # Abort reasons that flip the chat's durable status to failed (§5.2).
      FAILURE_REASONS  = %i[llm_error max_steps max_depth circuit_open].freeze

      def call(chat:, run_at:, decision: nil)
        run(chat, run_at, decision).tap do |result|
          mark_failed(chat, result)
        end
      end

      private

      def run(chat, run_at, decision)
        config = registry.agent_config_for(chat)
        signal = signal_factory.call(root_chat_id: chat.root.id, run_at: run_at)

        yield ensure_open(chat)                 # closed chats never run — no writes
        yield signal.acquire                    # fence CAS: stale delivery exits silently
        yield check_depth(chat, config.policy)
        yield route_decision(chat, decision) if decision

        advance(chat, config, signal)
      end

      # One line over Metrics/MethodLength: the loop body IS the spec §6.1
      # checkpoint sequence — splitting it would scatter the ordered gates.
      def advance(chat, config, signal) # rubocop:disable Metrics/MethodLength
        chat.running!
        session = session_factory.call(chat, config:, gate:, signal:)
        yield session.first_or_continue

        loop do
          trajectory = projection.from(chat)

          case signal.status                                        # ①
          in :superseded then return exit_superseded(chat)          # NO state writes (§8.2 rule 3)
          in :halt then chat.halted!
                        return Failure[:interrupted, "halted"]
          in :pause then chat.paused!
                         return suspended(chat, :paused)
          in :run then nil
          end

          return complete!(chat) if trajectory.finished?

          yield check_budget(trajectory, config.policy)             # ②
          yield breaker.check_run(trajectory, config.policy)        # ③

          case chat.reload.status.to_s                              # ④+⑤ set by adapters mid-heartbeat
          in "awaiting_confirmation" | "awaiting_input"
            return suspended(chat, chat.status.to_sym, pending: chat)
          in "blocked"
            pending = pending_descendant(chat)
            return suspended(chat, pending.status.to_sym, pending: pending)
          else nil
          end

          yield session.continue                                    # heartbeat: one more turn
        end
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

      def route_decision(_chat, _decision)
        raise NotImplementedError, "decision routing (§7.3 descent) arrives in Phase 4"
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

      def mark_failed(chat, result)
        return unless result.respond_to?(:failure?) && result.failure?
        return unless FAILURE_REASONS.include?(result.failure.first)

        chat.failed!
      end
    end
  end
end
