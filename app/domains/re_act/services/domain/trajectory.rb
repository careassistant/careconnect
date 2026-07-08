# frozen_string_literal: true

module ReAct
  module Domain
    # Read-model projection of a chat's messages into domain steps (spec §4.3).
    # Constructed by TrajectoryProjection (Phase 3) or test fakes — never
    # mutated; all loop decisions (budget, breaker, finish) derive from it.
    class Trajectory < Dry::Struct
      # Instance-based union: a plain struct union (Thought | ... | FinalAnswer)
      # coerces via to_h, silently turning a FinalAnswer into a Thought.
      Step = Types.Instance(Steps::Thought) |
        Types.Instance(Steps::Action) |
        Types.Instance(Steps::Observation) |
        Types.Instance(Steps::FinalAnswer)

      attribute :goal, Types::NonBlank
      attribute :depth, Types::Depth
      attribute :steps, Types::Array.of(Step).default([].freeze)

      def finished? = steps.last.is_a?(Steps::FinalAnswer)

      def action_count = steps.count { |step| step.is_a?(Steps::Action) }

      # Actions for one named tool — the adapter's ask_budget input.
      def action_count_for(tool_name)
        steps.count { |step| step.is_a?(Steps::Action) && step.tool_name == tool_name }
      end

      def final_answer = steps.reverse.find { |step| step.is_a?(Steps::FinalAnswer) }

      # Trailing consecutive failed observations — the run-level breaker input.
      def failure_streak
        steps.reverse
          .take_while { |step| !step.is_a?(Steps::FinalAnswer) }
          .select { |step| step.is_a?(Steps::Observation) }
          .take_while { |step| !step.success }
          .count
      end

      # Failed observations paired (by adjacency) to the named tool's actions —
      # the per-tool breaker input.
      def failed_count_for(tool_name)
        last_action = nil
        steps.count do |step|
          case step
          when Steps::Action
            last_action = step
            false
          when Steps::Observation
            !step.success && last_action&.tool_name == tool_name
          else
            false
          end
        end
      end

      # Spec §4.3 invariants; doubles as corrupt-history detection after
      # crashes or torn fence overlaps (checked by the resuming job, Phase 3).
      def violations
        list = []
        list << :observation_without_action if observation_without_action?
        list << :steps_after_final_answer if steps_after_final_answer?
        list << :multiple_pending_actions if pending_action_count > 1
        list
      end

      def valid? = violations.empty?

      private

      def observation_without_action?
        return true if steps.first.is_a?(Steps::Observation)

        steps.each_cons(2).any? do |prev, curr|
          curr.is_a?(Steps::Observation) && !prev.is_a?(Steps::Action)
        end
      end

      def steps_after_final_answer?
        index = steps.index { |step| step.is_a?(Steps::FinalAnswer) }
        !index.nil? && index < steps.size - 1
      end

      def pending_action_count
        steps.reduce(0) do |pending, step|
          case step
          when Steps::Action then pending + 1
          when Steps::Observation then pending.positive? ? pending - 1 : pending
          else pending
          end
        end
      end
    end
  end
end
