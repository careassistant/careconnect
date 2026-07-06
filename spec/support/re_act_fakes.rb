# frozen_string_literal: true

# Test doubles for the ReAct Phase 2 loop specs — no ActiveRecord. FakeChat
# mimics the §5.2 chat surface RunAgent touches; FakeChatSession is the
# scripted ChatSession; ScriptedWorld feeds the injected projection.
module ReActFakes
  class FakeChat
    STATUSES = %w[
      pending
      running
      blocked
      awaiting_confirmation
      awaiting_input
      paused
      completed
      failed
      halted
      closed
    ].freeze

    attr_accessor :status, :tree, :account, :agent, :pending_tool_call
    attr_reader :id, :depth, :goal, :writes

    def initialize(id: 1, depth: 0, goal: "test goal", status: "pending", root: nil, # rubocop:disable Metrics/ParameterLists
                   agent: "FakeAgent", account: :account, pending_tool_call: nil)
      @id                = id
      @depth             = depth
      @goal              = goal
      @status            = status
      @root              = root
      @writes            = []
      @tree              = [self]
      @agent             = agent
      @account           = account
      @pending_tool_call = pending_tool_call
    end

    STATUSES.each do |name|
      define_method(:"#{name}!") do
        @writes << name.to_sym
        @status = name
      end
    end

    def root = @root || self
    def reload = self
    def closed? = status == "closed"
  end

  class FakeChatSession < ReAct::Domain::Ports::ChatSession
    include Dry::Monads[:result]

    # turns: array of procs, each returning a Result. Called once per
    # first_or_continue/continue, in order.
    def initialize(turns:)
      super()
      @turns = turns.each
    end

    def first_or_continue = next_turn
    def continue = next_turn

    private

    def next_turn
      @turns.next.call
    rescue StopIteration
      Failure[:llm_error, "session script exhausted"]
    end
  end

  # Mutable step list the scripted turns append to; the projection reads it.
  class ScriptedWorld
    attr_reader :steps, :goal, :depth

    def initialize(goal: "test goal", depth: 0)
      @goal  = goal
      @depth = depth
      @steps = []
    end

    def projection
      world = self
      Class.new do
        define_method(:from) do |_chat|
          ReAct::Domain::Trajectory.new(
            goal: world.goal,
            depth: world.depth,
            steps: world.steps.dup
          )
        end
      end.new
    end
  end
end
