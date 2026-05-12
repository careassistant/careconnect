# frozen_string_literal: true

module Assistant
  # Raised by a sub-agent when entity resolution is ambiguous (e.g. multiple
  # customers match). Caught by Router/Planner, surfaced to the user.
  class NeedsClarification < StandardError
    attr_reader :reply, :agent_state

    def initialize(reply:, agent_state:)
      @reply       = reply
      @agent_state = agent_state
      super(reply)
    end
  end
end
