# frozen_string_literal: true

module ReAct
  module Domain
    # Pure domain service (spec §4.8) — failure counts are DERIVED from the
    # trajectory; the chat's messages are already the event log, so a counter
    # would be duplicate state that drifts on resume.
    class FailureBreaker
      include Dry::Monads[:result]

      # Run-level: the loop is thrashing → abort.
      def check_run(trajectory, policy)
        streak = trajectory.failure_streak
        if streak >= policy.max_consecutive_failures
          return Failure[:circuit_open, "#{streak} consecutive failures"]
        end

        Success()
      end

      # Per-tool: disable → the model reroutes (feedback, not abort).
      def open_for?(tool_name, trajectory, policy)
        trajectory.failed_count_for(tool_name) >= policy.tool_failure_threshold
      end
    end
  end
end
