# frozen_string_literal: true

module ReAct
  module Application
    # System prompt assembly (spec §9.1) — fixed slots, never one hand-written
    # blob. ROLE and ELICITATION come from the agent's config; REASONING and
    # OUTPUT are framework defaults; TOOLS is generated.
    class Prompt
      REASONING = <<~TEXT
        REASONING
        Work in a loop of Thought, Action, Observation. Think before acting.
        Before each tool call, state in one sentence what you are doing and why.
        Read every observation — including failed ones — as information to
        reason about; replan or ask rather than repeating a failing approach.
      TEXT

      OUTPUT = <<~TEXT
        OUTPUT
        When the goal is achieved (or cannot be), reply with your final answer
        as plain text and call no tools. State any assumptions you made.
      TEXT

      NO_TOOLS    = "TOOLS\nYou have no tools. Reason directly and answer."
      SCHEMA_NOTE = "Your final answer must conform to the declared output schema, " \
                    "including a `message` field with your human-readable summary."

      class << self
        def system_for(config, tools = config.tools)
          [
            "ROLE\n#{config.role_prompt}",
            REASONING,
            tools_slot(tools),
            config.elicitation_prompt,
            output_slot(config)
          ].map(&:strip).join("\n\n")
        end

        private

        def tools_slot(tools)
          return NO_TOOLS if tools.empty?

          "TOOLS\n#{tools.map { |tool| "- #{tool.name}: #{tool.description}" }.join("\n")}"
        end

        def output_slot(config)
          return OUTPUT unless config.output_schema

          "#{OUTPUT.strip}\n#{SCHEMA_NOTE}"
        end
      end
    end
  end
end
