# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::RunAgent do
  include Dry::Monads[:result]

  def steps_mod = ReAct::Domain::Steps
  def outcome_mod = ReAct::Domain::RunOutcome

  let(:world) { ReActFakes::ScriptedWorld.new }
  let(:chat) { ReActFakes::FakeChat.new }
  let(:fence) { ReAct::Application::Signals::AtomicSignal::Fence.new }
  let(:signal) { ReAct::Application::Signals::AtomicSignal.new(run_at: 1.0, fence:) }
  let(:policy) { ReAct::Domain::Policy.new(max_steps: 5, max_consecutive_failures: 2, max_depth: 2) }
  let(:tools) { @tools ||= [] }
  let(:config) do
    ReAct::Domain::AgentConfig.new(
      name: "tester",
      description: "d",
      model: "fake",
      role_prompt: "You are a test agent.",
      elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
      policy: policy,
      tools: tools
    )
  end

  let(:registry) do
    cfg = config
    Class.new { define_method(:agent_config_for) { |_chat| cfg } }.new
  end
  let(:gate) { ReAct::Domain::Ports::ConfirmationGate.new }
  let(:applier_calls) { [] }
  let(:decision_applier) do
    calls = applier_calls
    Class.new do
      include Dry::Monads[:result]
      define_method(:call) do |**kwargs|
        calls << [:call, kwargs]
        Success()
      end
      define_method(:stamp_pending) do |_chat, **kwargs|
        calls << [:stamp, kwargs]
        Success()
      end
    end.new
  end

  def stub_config_tools(tools)
    @tools = tools
  end

  def thought = steps_mod::Thought.new(text: "hm")
  def act_step = steps_mod::Action.new(tool_name: "lookup")
  def obs(success: true) = steps_mod::Observation.new(content: success ? "ok" : "err", success:)
  def final(text = "done") = steps_mod::FinalAnswer.new(text:)

  def run_agent(session)
    described_class.new(
      registry:,
      breaker: ReAct::Domain::FailureBreaker.new,
      gate:,
      # Keyword names below are the factory calling contracts RunAgent invokes
      # with — renaming them (even to _-prefixed) breaks the call sites.
      session_factory: ->(_chat, config:, gate:, signal:) { session }, # rubocop:disable Lint/UnusedBlockArgument
      signal_factory: ->(root_chat_id:, run_at:) { signal }, # rubocop:disable Lint/UnusedBlockArgument
      projection: world.projection,
      decision_applier: decision_applier
    )
  end

  def run(session_turns, decision: nil, run_at: 1.0)
    session = ReActFakes::FakeChatSession.new(turns: session_turns)
    run_agent(session).call(chat:, run_at:, decision:)
  end

  describe "completion" do
    it "runs turns until the trajectory finishes, flips completed, returns the root id" do
      result = run(
        [
          lambda {
            world.steps.push(thought, act_step, obs)
            Success()
          },
          lambda {
            world.steps.push(final)
            Success()
          }
        ]
      )
      expect(result).to eq(Success(outcome_mod::Completed.new(chat_id: chat.id)))
      expect(chat.status).to eq("completed")
      expect(chat.writes).to eq(%i[running completed])
    end

    it "completes immediately when the first turn is a final answer" do
      result = run(
        [
          lambda {
            world.steps.push(final)
            Success()
          }
        ]
      )
      expect(result).to be_success
      expect(chat.status).to eq("completed")
    end
  end

  describe "aborts" do
    it "fails with :llm_error when the session fails, and flips the chat failed" do
      result = run([-> { Failure[:llm_error, "boom"] }])
      expect(result).to eq(Failure[:llm_error, "boom"])
      expect(chat.status).to eq("failed")
    end

    it "fails with :max_steps when the action budget is spent" do
      turns  = Array.new(5) do
        lambda {
          world.steps.push(act_step, obs)
          Success()
        }
      end
      result = run(turns)
      expect(result).to be_failure
      expect(result.failure.first).to eq(:max_steps)
      expect(chat.status).to eq("failed")
    end

    it "fails with :circuit_open on a trailing failure streak" do
      result = run(
        [
          lambda {
            world.steps.push(act_step, obs(success: false), act_step, obs(success: false))
            Success()
          }
        ]
      )
      expect(result.failure.first).to eq(:circuit_open)
      expect(chat.status).to eq("failed")
    end

    it "fires re_act.breaker_trip at run-level when the circuit opens" do
      events = []
      ActiveSupport::Notifications.subscribe("re_act.breaker_trip") { |*, payload| events << payload }

      run(
        [
          lambda {
            world.steps.push(act_step, obs(success: false), act_step, obs(success: false))
            Success()
          }
        ]
      )

      expect(events).to eq([{chat_id: chat.id, scope: :run, tool_name: nil}])
    ensure
      ActiveSupport::Notifications.unsubscribe("re_act.breaker_trip")
    end

    it "fails with :max_depth before running when the chat is too deep" do
      deep_chat = ReActFakes::FakeChat.new(depth: 3)
      session   = ReActFakes::FakeChatSession.new(turns: [])
      result    = run_agent(session).call(chat: deep_chat, run_at: 1.0)
      expect(result.failure.first).to eq(:max_depth)
      expect(deep_chat.status).to eq("failed")
      expect(deep_chat.writes).to eq([:failed])
    end
  end

  describe "closed chats (spec v2.2)" do
    it "refuses to run with no state writes" do
      closed  = ReActFakes::FakeChat.new(status: "closed")
      session = ReActFakes::FakeChatSession.new(turns: [])
      result  = run_agent(session).call(chat: closed, run_at: 1.0)
      expect(result.failure.first).to eq(:closed)
      expect(closed.writes).to be_empty
      expect(closed.status).to eq("closed")
    end
  end

  describe "route_decision (spec §7.3)" do
    def delegation_port(result)
      Class.new(ReAct::Domain::Ports::Tool) do
        include Dry::Monads[:result]
        define_method(:name) { "demo" }
        def description = "d"
        def schema = {}
        def delegation? = true
        define_method(:call) { |context:, goal:, decision: nil| result } # rubocop:disable Lint/UnusedBlockArgument
      end.new
    end

    def pending_call(name: "demo", goal: "frozen goal")
      Struct.new(:name, :arguments).new(name, {"goal" => goal})
    end

    it "applies the decision locally on an awaiting chat, then the loop continues" do
      chat.status = "awaiting_confirmation"
      result      = run(
        [
          lambda {
            world.steps.push(final)
            Success()
          }
        ],
        decision: "approve"
      )

      expect(applier_calls.first.first).to eq(:call)
      expect(result).to be_success
      expect(chat.status).to eq("completed")
    end

    it "replays the frozen delegation on a blocked chat and stamps the child's answer" do
      chat.status            = "blocked"
      chat.pending_tool_call = pending_call
      port                   = delegation_port(Success("child answer"))
      stub_config_tools([port])

      result = run(
        [
          lambda {
            world.steps.push(final)
            Success()
          }
        ],
        decision: "approve"
      )

      expect(applier_calls).to include([:stamp, {content: "child answer", success: true}])
      expect(result).to be_success
    end

    it "stamps a not-authorized failure without calling the port when allowed? denies (§9.2)" do
      chat.status            = "blocked"
      chat.pending_tool_call = pending_call
      denied_port            = Class.new(ReAct::Domain::Ports::Tool) do
        include Dry::Monads[:result]
        define_method(:name) { "demo" }
        def description = "d"
        def schema = {}
        def delegation? = true
        def allowed?(_context) = false
        def call(context:, goal:, decision: nil) = raise("must not be called") # rubocop:disable Lint/UnusedMethodArgument
      end.new
      stub_config_tools([denied_port])

      result = run(
        [
          lambda {
            world.steps.push(final)
            Success()
          }
        ],
        decision: "approve"
      )

      expect(applier_calls).to include(
        [:stamp, {content: "not authorized for tool 'demo'", success: false}]
      )
      expect(result).to be_success
    end

    it "returns the Suspended outcome without advancing when the tree parks again" do
      suspended              = ReAct::Domain::RunOutcome::Suspended.new(
        chat_id: chat.id, reason: :awaiting_input, pending_chat_id: 99
      )
      chat.status            = "blocked"
      chat.pending_tool_call = pending_call
      stub_config_tools([delegation_port(Success(suspended))])

      result = run([], decision: "Berlin")

      expect(result).to eq(Success(suspended))
      expect(chat.writes).to be_empty
    end

    it "stamps a failure observation when the replayed child hard-fails" do
      chat.status            = "blocked"
      chat.pending_tool_call = pending_call
      stub_config_tools([delegation_port(Failure[:tool_error, "sub-agent failed (max_depth): x"])])

      run(
        [
          lambda {
            world.steps.push(final)
            Success()
          }
        ],
        decision: "approve"
      )

      expect(applier_calls).to include(
        [:stamp, {content: "sub-agent failed (max_depth): x", success: false}]
      )
    end

    it "refuses a decision on a chat in any other status, with no writes" do
      chat.status = "running"
      result      = run([], decision: "approve")

      expect(result.failure.first).to eq(:invalid_decision)
      expect(chat.writes).to be_empty
    end
  end

  describe "suspensions (adapter-set statuses, §9)" do
    it "returns Suspended(:awaiting_confirmation) with itself as pending" do
      result = run(
        [
          lambda {
            world.steps.push(thought, act_step)
            chat.status = "awaiting_confirmation"
            Success()
          }
        ]
      )
      expect(result).to eq(
        Success(
          outcome_mod::Suspended.new(
            chat_id: chat.id, reason: :awaiting_confirmation, pending_chat_id: chat.id
          )
        )
      )
    end

    it "returns Suspended(:awaiting_input) when elicitation parked the chat" do
      result = run(
        [
          lambda {
            world.steps.push(thought, act_step)
            chat.status = "awaiting_input"
            Success()
          }
        ]
      )
      expect(result.value!.reason).to eq(:awaiting_input)
    end

    it "surfaces the pending descendant when blocked (§7.2 cascade)" do
      child     = ReActFakes::FakeChat.new(id: 2, depth: 1, status: "awaiting_confirmation")
      chat.tree = [chat, child]
      result    = run(
        [
          lambda {
            world.steps.push(thought, act_step)
            chat.status = "blocked"
            Success()
          }
        ]
      )
      expect(result).to eq(
        Success(
          outcome_mod::Suspended.new(
            chat_id: chat.id, reason: :awaiting_confirmation, pending_chat_id: child.id
          )
        )
      )
    end

    it "fails cleanly with :invalid_state instead of crashing when blocked with no qualifying descendant" do
      chat.tree = [chat] # no descendant at all — an invariant violation
      result    = run(
        [
          lambda {
            world.steps.push(act_step, obs)
            chat.status = "blocked"
            Success()
          }
        ]
      )
      expect(result.failure.first).to eq(:invalid_state)
      expect(chat.status).to eq("failed")
    end
  end

  describe "interrupts (§8.3)" do
    it "pauses: paused status, Suspended(:paused), resumable" do
      result = run(
        [
          lambda {
            world.steps.push(act_step, obs)
            signal.pause!
            Success()
          }
        ]
      )
      expect(result).to eq(Success(outcome_mod::Suspended.new(chat_id: chat.id, reason: :paused)))
      expect(chat.status).to eq("paused")
    end

    it "defers to the blocked cascade instead of self-pausing when a descendant already paused" do
      child     = ReActFakes::FakeChat.new(id: 2, depth: 1, status: "paused")
      chat.tree = [chat, child]
      result    = run(
        [
          lambda {
            world.steps.push(act_step, obs)
            chat.status = "blocked"
            signal.pause!
            Success()
          }
        ]
      )
      expect(result).to eq(
        Success(outcome_mod::Suspended.new(chat_id: chat.id, reason: :paused, pending_chat_id: child.id))
      )
      expect(chat.status).to eq("blocked") # NOT overwritten — the child owns :paused
    end

    it "halts: halted status, Failure[:interrupted], terminal" do
      result = run(
        [
          lambda {
            world.steps.push(act_step, obs)
            signal.halt!
            Success()
          }
        ]
      )
      expect(result).to eq(Failure[:interrupted, "halted"])
      expect(chat.status).to eq("halted")
    end
  end

  describe "the run_at fence (§8.2)" do
    it "exits silently on stale delivery — acquire loses, zero writes" do
      ReAct::Application::Signals::AtomicSignal.new(run_at: 2.0, fence:).acquire
      result = run([], run_at: 1.0)
      expect(result).to eq(Failure[:interrupted, "superseded"])
      expect(chat.writes).to be_empty
    end

    it "stands down mid-run when superseded — no writes after running!" do
      newer  = ReAct::Application::Signals::AtomicSignal.new(run_at: 2.0, fence:)
      result = run(
        [
          lambda {
            world.steps.push(act_step, obs)
            newer.acquire
            Success()
          }
        ]
      )
      expect(result).to eq(Failure[:interrupted, "superseded"])
      expect(chat.writes).to eq([:running])   # nothing after the takeover
      expect(chat.status).to eq("running")    # the successor owns the row
    end
  end

  describe "per-turn listener (on_turn)" do
    def run_with_listener(session_turns, listener)
      session = ReActFakes::FakeChatSession.new(turns: session_turns)
      run_agent(session).call(chat:, run_at: 1.0, on_turn: listener)
    end

    it "invokes the listener once per completed turn with the turn's steps" do
      seen = []
      run_with_listener(
        [
          lambda {
            world.steps.push(thought, act_step, obs)
            Success()
          },
          lambda {
            world.steps.push(final)
            Success()
          }
        ],
        ->(steps) { seen << steps }
      )
      expect(seen).to eq(
        [
          [thought, act_step, obs],
          [thought, act_step, obs, final]
        ]
      )
    end

    it "does not invoke the listener for a turn whose heartbeat fails" do
      seen = []
      run_with_listener([-> { Failure[:llm_error, "boom"] }], ->(steps) { seen << steps })
      expect(seen).to be_empty
    end

    it "isolates a raising listener so the run still completes" do
      result = run_with_listener(
        [
          lambda {
            world.steps.push(final)
            Success()
          }
        ],
        ->(_steps) { raise "listener boom" }
      )
      expect(result).to be_success
      expect(chat.status).to eq("completed")
    end
  end
end
