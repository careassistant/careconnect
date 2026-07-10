# frozen_string_literal: true

module ReAct
  module Tools
    # Read-only, records-only listing tool scoped per agent to a whitelist of
    # Registry models. Filled in by Task 5 of
    # docs/superpowers/plans/2026-07-10-scoped-query-tool.md.
    class Query < Domain::Ports::Tool
    end
  end
end
