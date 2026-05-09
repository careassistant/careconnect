# frozen_string_literal: true

module Assistant
  # v2 task-scoped agent base. Plain Ruby state machine.
  # Subclasses live under Assistant::AI::Agents::* and own one user intent.
  # The v1 RubyLLM-based base lives at Assistant::ChatBaseAgent.
  class BaseAgent
    AFFIRMATIVE = /\A(yes|y|confirm|go ahead|ok|okay|sure|yep|yup|proceed)\b/i.freeze
    NEGATIVE    = /\A(no|n|cancel|stop|change|edit|abort)\b/i.freeze

    def self.affirmative?(msg) = msg.to_s.strip.match?(AFFIRMATIVE)
    def self.negative?(msg)    = msg.to_s.strip.match?(NEGATIVE)

    def initialize(state = {})
      state      = state.to_h.deep_symbolize_keys
      @state     = (state[:state] || initial_state).to_sym
      @collected = state[:collected] || {}
      restore(state)
    end

    # Single-intent entry. Called by Router on every turn while active.
    # Returns one of:
    #   { reply:, agent_state: }                       # mid-workflow
    #   { action:, params:, done: true, summary: }     # ready to execute
    #   { reply:, done: true, summary: }               # finished, no action
    def advance(_user_message)
      raise NotImplementedError, "#{self.class}#advance must be implemented"
    end

    # Planner entry. Pre-feeds params; default skips :collecting → :confirming.
    def advance_with_params(params)
      @collected = params.to_h.symbolize_keys
      resolve_entities!
      @state = :confirming
      { reply: confirmation_summary, agent_state: serialize }
    end

    def serialize
      { state: @state, collected: @collected }.merge(extra_serialize)
    end

    private

    def initial_state         = :resolving
    def restore(_state)       = nil
    def extra_serialize       = {}
    def resolve_entities!     = nil
    def confirmation_summary  = raise(NotImplementedError, "#{self.class}#confirmation_summary must be implemented")

    def affirmative?(msg) = self.class.affirmative?(msg)
    def negative?(msg)    = self.class.negative?(msg)
  end
end
