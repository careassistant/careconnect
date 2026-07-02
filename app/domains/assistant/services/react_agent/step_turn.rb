# frozen_string_literal: true

module Assistant
  class ReactAgent
    # One Thought/Action turn. All fields come back as strings from the
    # structured output; action_input is decoded to a Hash by parse_action_input.
    StepTurn = Struct.new(:thought, :action, :action_input, :answer, keyword_init: true) do
      def final? = action == FINAL_ANSWER
    end
  end
end
