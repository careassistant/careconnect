# frozen_string_literal: true

module ReAct
  module Domain
    module Ports
      # The tool port (spec §4.7). "context" is a reserved param name — never
      # declare it in a schema. Contract:
      #   Success(String|Hash)       → Observation(success: true)
      #   Failure[:tool_error, msg]  → Observation(success: false)
      class Tool
        def name = raise NotImplementedError
        def description = raise NotImplementedError
        def schema = raise NotImplementedError

        # true ⇒ a human confirms each execution (spec §9.2).
        def confirmable? = false

        # true ⇒ this tool runs a whole sub-agent (AgentTool). The adapter exempts
        # delegations from step_timeout — the child has its own budget guards.
        def delegation? = false

        # Authorization: may this chat's user EVER invoke this tool? Checked
        # before the gate on every execution (spec §9.2, v2.2).
        def allowed?(_context) = true

        def call(context:, **_args) = raise NotImplementedError
      end
    end
  end
end
