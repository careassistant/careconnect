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

        # true ⇒ this tool asks the human a question (AskUserTool). The adapter
        # enforces the policy's ask_budget on elicitation tools per run.
        def elicitation? = false

        # Read-only pre-park validation for confirmable tools: return an error
        # message String when the FROZEN args could never execute (a code that
        # resolves to no record, an invalid enum value), nil when they look
        # runnable. The adapter checks this before suspending so a human is
        # never asked to approve arguments that are already known to fail —
        # the model gets the error observation immediately and self-corrects
        # in the same turn instead. Mirror #call's own early guards (same
        # messages); #call still validates on approve, so drift here degrades
        # to the old behavior, never to a bad write. Args arrive with String
        # keys, same as #confirmation_message.
        def preflight(_args) = nil

        # true ⇒ this tool runs a whole sub-agent (AgentTool). The adapter exempts
        # delegations from step_timeout — the child has its own budget guards.
        def delegation? = false

        # Authorization: may this chat's user EVER invoke this tool? Checked
        # before the gate on every execution (spec §9.2, v2.2).
        def allowed?(_context) = true

        # Human-readable "please confirm" text shown before this tool executes
        # (spec §9.2's suspension prompt). Default: readable-but-generic —
        # override for anything domain-aware (see Tools::FinishSession for a
        # Translation-backed example).
        def confirmation_message(args)
          pairs = args.map { |k, v| "#{k.to_s.tr("_", " ")}: #{v}" }.join(", ")
          "#{name.to_s.tr("_", " ").capitalize}#{pairs.present? ? " (#{pairs})" : ""} — confirm?"
        end

        def call(context:, **_args) = raise NotImplementedError
      end
    end
  end
end
