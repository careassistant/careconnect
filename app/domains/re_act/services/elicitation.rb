# frozen_string_literal: true

module ReAct
  # Elicitation prompt constants (spec §4.5, §9.3).
  module Elicitation
    ZERO_BUDGET = <<~TEXT
      ELICITATION POLICY
      Budget: 0 questions. Never ask the user anything. If a required detail is
      missing, proceed with an explicit assumption and list every assumption you
      made in your final answer.
    TEXT
  end
end
