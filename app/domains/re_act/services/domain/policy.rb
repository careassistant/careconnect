# frozen_string_literal: true

module ReAct
  module Domain
    # Loop guards (spec §4.4): budgets, breaker thresholds, confirmation mode.
    class Policy < Dry::Struct
      attribute :max_steps, Types::Strict::Integer.default(10)
      attribute :max_depth, Types::Strict::Integer.default(2)
      # Questions an elicitation tool (ask_user) may ask per run — enforced by
      # the adapter, not just the elicitation prompt (see ask_budget_spent?).
      attribute :ask_budget, Types::Strict::Integer.default(2)
      attribute :step_timeout, Types::Strict::Integer.default(60)
      attribute :max_consecutive_failures, Types::Strict::Integer.default(3)
      attribute :tool_failure_threshold, Types::Strict::Integer.default(2)
      attribute :confirmation_mode,
        Types::Strict::Symbol
          .default(:confirmable_tools)
          .enum(:never, :confirmable_tools, :all_actions)
      attribute :confirmation_ttl, Types::Strict::Integer.default(86_400)
    end
  end
end
