# frozen_string_literal: true

module Assistant
  class ReactAgent
    # One Thought/Action turn. Parses itself from raw data — either
    # StepAgent's structured output (a Hash or JSON string, action_input
    # still JSON-encoded) or a persisted `ai_session["react"]["step"]`
    # snapshot (action_input already decoded) — #parse_action_input handles
    # both shapes.
    class StepTurn
      attr_reader :thought, :action, :action_input, :answer

      # Returns a StepTurn, or nil when the data is unparseable or names an
      # action outside the calling agent's action list.
      def self.from(data, actions: ReactAgent.actions)
        parsed = data.is_a?(Hash) ? data : JSON.parse(data.to_s)
        parsed = parsed.transform_keys(&:to_s)

        action = parsed["action"].to_s
        return nil unless actions.include?(action)

        new(
          thought: parsed["thought"].to_s,
          action: action,
          action_input: parse_action_input(parsed["action_input"]),
          answer: parsed["answer"].to_s
        )
      rescue JSON::ParserError
        nil
      end

      def self.parse_action_input(raw)
        return raw if raw.is_a?(Hash)
        return {} if raw.blank?

        parsed = JSON.parse(raw.to_s)
        parsed.is_a?(Hash) ? parsed : {}
      rescue JSON::ParserError
        {}
      end

      def initialize(thought:, action:, action_input:, answer:)
        @thought      = thought
        @action       = action
        @action_input = action_input
        @answer       = answer
      end

      def final?
        action == FINAL_ANSWER
      end

      def to_h
        {thought: thought, action: action, action_input: action_input, answer: answer}
      end
    end
  end
end
