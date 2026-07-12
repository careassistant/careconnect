# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Tools::RubyLLMToolAdapter do
  include Dry::Monads[:result]

  let(:account) { create(:account) }
  let(:chat) { ReAct::Chat.create!(account:, goal: "g", status: :running, agent: "DemoAgent") }
  let(:policy) { ReAct::Domain::Policy.new(step_timeout: 1) }
  let(:gate) { ReAct::Infrastructure::Gates::SuspendingGate.new }
  let(:signal) { ReAct::Application::Signals::AtomicSignal.new(run_at: 1.0) }
  let(:outcomes) { [] }

  let(:port_class) do
    Class.new(ReAct::Domain::Ports::Tool) do
      include Dry::Monads[:result]
      attr_reader :calls

      def initialize = @calls = [] # rubocop:disable Lint/MissingSuper
      def name = "lookup"
      def description = "Looks things up"
      def schema = {city: {type: :string, description: "City", required: true}}.freeze

      def call(context:, **args)
        @calls << [context, args]
        Success("code for #{args[:city]} is ZX-99")
      end
    end
  end
  let(:port) { port_class.new }

  def adapter(the_port = port, the_signal: signal, **kwargs)
    described_class.new(
      the_port,
      chat:,
      policy:,
      gate:,
      signal: the_signal,
      breaker: ReAct::Domain::FailureBreaker.new,
      projection: ReAct::Infrastructure::Persistence::TrajectoryProjection,
      on_outcome: ->(outcome) { outcomes << outcome },
      **kwargs
    )
  end

  it "satisfies the RubyLLM tool surface from the port" do
    expect(adapter.name).to eq("lookup")
    expect(adapter.description).to eq("Looks things up")
    expect(adapter.params_schema).to eq(
      "type" => "object",
      "properties" => {"city" => {"type" => "string", "description" => "City"}},
      "required" => ["city"],
      "additionalProperties" => false,
      "strict" => true
    )
  end

  it "emits items for array params" do
    array_port = Class.new(port_class) do
      def schema = {options: {type: :array, description: "labels"}}.freeze
    end.new
    schema     = adapter(array_port).params_schema
    expect(schema["properties"]["options"]).to eq(
      "type" => "array", "description" => "labels", "items" => {"type" => "string"}
    )
  end

  it "runs the port and halts with the success payload, recording outcome true" do
    result = adapter.execute(city: "Paris")
    expect(result).to be_a(RubyLLM::Tool::Halt)
    expect(result.content).to eq("code for Paris is ZX-99")
    expect(outcomes).to eq([true])
  end

  it "builds the ToolContext from the chat (§4.7)" do
    adapter.execute(city: "Paris")
    context = port.calls.first.first
    expect(context.chat).to eq(chat)
    expect(context.user).to eq(account)
    expect(context.agent_name).to eq("DemoAgent")
    expect(context.depth).to eq(0)
    expect(context.tool_call).to be_nil # no current_tool_call_id supplied — default reader yields nil
  end

  it "builds the ToolContext with the resolved ToolCall row and the signal's run_at" do
    tool_call_row = instance_double(ReAct::ToolCall)
    allow(ReAct::ToolCall).to receive(:find_by).with(tool_call_id: "llm-id-1").and_return(tool_call_row)

    adapter(current_tool_call_id: -> { "llm-id-1" }).execute(city: "Paris")

    context = port.calls.first.first
    expect(context.tool_call).to eq(tool_call_row)
    expect(context.run_at).to eq(signal.run_at)
  end

  it "JSON-encodes a non-String success payload before halting" do
    hashy  = Class.new(port_class) do
      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, **_args) = Success({city: "Paris", code: "ZX-99"})
      # rubocop:enable Lint/UnusedMethodArgument
    end.new
    result = adapter(hashy).execute(city: "Paris")
    expect(result.content).to eq({city: "Paris", code: "ZX-99"}.to_json)
    expect(outcomes).to eq([true])
  end

  it "halts a Failure from the port as an error observation (outcome false)" do
    failing = Class.new(port_class) do
      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, **_args) = Failure[:tool_error, "no rows matched"]
      # rubocop:enable Lint/UnusedMethodArgument
    end.new
    result  = adapter(failing).execute(city: "Nowhere")
    expect(result.content).to eq("no rows matched")
    expect(outcomes).to eq([false])
  end

  it "fires re_act.gate with the decision on every gate check" do
    events = []
    ActiveSupport::Notifications.subscribe("re_act.gate") { |*, payload| events << payload }

    adapter.execute(city: "Paris")

    expect(events).to eq([{chat_id: chat.id, tool_name: "lookup", decision: :proceed}])
  ensure
    ActiveSupport::Notifications.unsubscribe("re_act.gate")
  end

  it "fires re_act.tool_call with success true on a successful run" do
    events = []
    ActiveSupport::Notifications.subscribe("re_act.tool_call") { |*, payload| events << payload }

    adapter.execute(city: "Paris")

    expect(events).to eq([{chat_id: chat.id, tool_name: "lookup", success: true}])
  ensure
    ActiveSupport::Notifications.unsubscribe("re_act.tool_call")
  end

  it "fires re_act.tool_call with success false on a port Failure" do
    failing = Class.new(port_class) do
      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, **_args) = Failure[:tool_error, "no rows matched"]
      # rubocop:enable Lint/UnusedMethodArgument
    end.new
    events  = []
    ActiveSupport::Notifications.subscribe("re_act.tool_call") { |*, payload| events << payload }

    adapter(failing).execute(city: "Nowhere")

    expect(events).to eq([{chat_id: chat.id, tool_name: "lookup", success: false}])
  ensure
    ActiveSupport::Notifications.unsubscribe("re_act.tool_call")
  end

  it "refuses an unauthorized call before the gate (outcome false, port never runs)" do
    denied = Class.new(port_class) do
      def allowed?(_context) = false
    end.new
    result = adapter(denied).execute(city: "Paris")
    expect(result.content).to include("not authorized for tool 'lookup'")
    expect(denied.calls).to be_empty
    expect(outcomes).to eq([false])
  end

  it "suspends a confirmable tool: chat flips, port never runs, outcome is the nil marker" do
    confirmable = Class.new(port_class) do
      def confirmable? = true
    end.new
    result      = adapter(confirmable).execute(city: "Paris")
    expect(chat.reload.status).to eq("awaiting_confirmation")
    expect(result.content).to include("awaiting confirmation")
    expect(confirmable.calls).to be_empty
    expect(outcomes).to eq([nil])
  end

  describe "preflight (pre-park validation)" do
    it "halts a confirmable tool's failing preflight as an error observation instead of parking" do
      guarded = Class.new(port_class) do
        def confirmable? = true
        def preflight(args) = "no city found for '#{args["city"]}'"
      end.new

      result = adapter(guarded).execute(city: "Nowhere")

      expect(chat.reload.status).to eq("running")
      expect(result.content).to eq("no city found for 'Nowhere'")
      expect(guarded.calls).to be_empty
      expect(outcomes).to eq([false])
    end

    it "passes String-keyed args to preflight and still parks when it returns nil" do
      guarded = Class.new(port_class) do
        def confirmable? = true
      end.new
      seen    = nil
      allow(guarded).to receive(:preflight) do |args|
        seen = args
        nil
      end

      adapter(guarded).execute(city: "Paris")

      expect(seen).to eq("city" => "Paris")
      expect(chat.reload.status).to eq("awaiting_confirmation")
    end

    it "never preflights a non-confirmable tool" do
      allow(port).to receive(:preflight)
      adapter.execute(city: "Paris")
      expect(port).not_to have_received(:preflight)
    end
  end

  describe "ask budget enforcement" do
    let(:asking_port) do
      Class.new(port_class) do
        def name = "ask_user"
        def elicitation? = true
      end.new
    end

    # Interleaved action/observation pairs, same as the breaker examples —
    # two simultaneously-pending Actions would trip the §4.3 invariants.
    def persist_ask_actions(count)
      count.times do |i|
        message   = chat.messages.create!(role: "assistant", content: "ask #{i}")
        tool_call = message.tool_calls.create!(tool_call_id: "ask#{i}", name: "ask_user", arguments: {})
        chat.messages.create!(role: "tool", content: "answer #{i}", parent_tool_call: tool_call, tool_success: true)
      end
    end

    it "halts an elicitation call past the policy's ask_budget without running the port" do
      persist_ask_actions(3)

      result = adapter(asking_port).execute(city: "one more?")

      expect(result.content).to include("ask budget")
      expect(asking_port.calls).to be_empty
      expect(outcomes).to eq([false])
    end

    it "lets an elicitation call through while the budget lasts" do
      persist_ask_actions(2)

      result = adapter(asking_port).execute(city: "still fine?")

      expect(result.content).to include("code for still fine? is ZX-99")
      expect(outcomes).to eq([true])
    end

    it "never budget-checks a non-elicitation tool, whatever its name's history" do
      persist_ask_actions(3)

      result = adapter.execute(city: "Paris")

      expect(result.content).to eq("code for Paris is ZX-99")
      expect(outcomes).to eq([true])
    end
  end

  it "halts with the breaker message once the tool's failures reach the threshold" do
    # Interleave action/observation pairs — two simultaneously-pending
    # Actions would trip the §4.3 invariants inside the projection.
    2.times do |i|
      message   = chat.messages.create!(role: "assistant", content: "try #{i}")
      tool_call = message.tool_calls.create!(tool_call_id: "f#{i}", name: "lookup", arguments: {})
      chat.messages.create!(role: "tool", content: "err", parent_tool_call: tool_call, tool_success: false)
    end
    result = adapter.execute(city: "Paris")
    expect(result.content).to include("disabled after repeated failures")
    expect(port.calls).to be_empty
    expect(outcomes).to eq([false])
  end

  it "fires re_act.breaker_trip at tool-level once the per-tool threshold trips" do
    2.times do |i|
      message   = chat.messages.create!(role: "assistant", content: "try #{i}")
      tool_call = message.tool_calls.create!(tool_call_id: "bt#{i}", name: "lookup", arguments: {})
      chat.messages.create!(role: "tool", content: "err", parent_tool_call: tool_call, tool_success: false)
    end
    events = []
    ActiveSupport::Notifications.subscribe("re_act.breaker_trip") { |*, payload| events << payload }

    adapter.execute(city: "Paris")

    expect(events).to eq([{chat_id: chat.id, scope: :tool, tool_name: "lookup"}])
  ensure
    ActiveSupport::Notifications.unsubscribe("re_act.breaker_trip")
  end

  it "halts invalid args as an error observation without running the port" do
    result = adapter.execute(limit: 3)
    expect(result.content).to include("invalid arguments")
    expect(port.calls).to be_empty
    expect(outcomes).to eq([false])
  end

  # Role prompts teach codes as "#C..." display strings; models occasionally
  # pass the prefix through. Raw codes never contain '#', so the boundary
  # strips it instead of burning a corrective observation (and a breaker
  # strike) per slip.
  it "strips a leading '#' from *_code and *_codes args, leaving others alone" do
    code_port = Class.new(port_class) do
      def schema
        {
          customer_code: {type: :string, description: "code"},
          service_codes: {type: :array, description: "codes"},
          note: {type: :string, description: "free text"}
        }.freeze
      end
    end.new

    adapter(code_port).execute(customer_code: "#C9Q3X", service_codes: ["#SVC1", "SVC2"], note: "#hash stays")

    expect(code_port.calls.sole.last).to eq(
      customer_code: "C9Q3X", service_codes: %w[SVC1 SVC2], note: "#hash stays"
    )
  end

  it "halts a timeout as an error observation" do
    slow   = Class.new(port_class) do
      def call(context:, **_args) # rubocop:disable Lint/UnusedMethodArgument
        sleep 2
        Success("late")
      end
    end.new
    result = adapter(slow).execute(city: "Paris")
    expect(result.content).to include("timed out")
    expect(outcomes).to eq([false])
  end

  it "stands down without executing when the fence is superseded (nil marker)" do
    fence  = ReAct::Application::Signals::AtomicSignal::Fence.new
    mine   = ReAct::Application::Signals::AtomicSignal.new(run_at: 1.0, fence:)
    ReAct::Application::Signals::AtomicSignal.new(run_at: 2.0, fence:).acquire
    result = adapter(the_signal: mine).execute(city: "Paris")
    expect(result.content).to include("superseded")
    expect(port.calls).to be_empty
    expect(outcomes).to eq([nil])
  end

  it "rolls back the tool's own writes if a newer dispatch takes the fence mid-execution" do
    fence    = ReAct::Application::Signals::AtomicSignal::Fence.new
    mine     = ReAct::Application::Signals::AtomicSignal.new(run_at: 1.0, fence:)
    takeover = Class.new(port_class) do
      define_method(:call) do |context:, **args|
        context.chat.messages.create!(role: "assistant", content: "side effect from #{args[:city]}")
        # Simulates a fresher dispatch acquiring the fence WHILE this tool
        # runs (not before it started, which the earlier test covers).
        ReAct::Application::Signals::AtomicSignal.new(run_at: 2.0, fence:).acquire
        Success("done")
      end
    end.new

    result = adapter(takeover, the_signal: mine).execute(city: "Paris")

    expect(result.content).to include("superseded")
    expect(outcomes).to eq([nil])
    expect(chat.reload.messages.where(content: "side effect from Paris")).to be_empty
  end

  it "does not roll back a delegation port even if the fence flips mid-execution" do
    fence      = ReAct::Application::Signals::AtomicSignal::Fence.new
    mine       = ReAct::Application::Signals::AtomicSignal.new(run_at: 1.0, fence:)
    delegating = Class.new(port_class) do
      def delegation? = true

      define_method(:call) do |context:, **args|
        context.chat.messages.create!(role: "assistant", content: "side effect from #{args[:city]}")
        ReAct::Application::Signals::AtomicSignal.new(run_at: 2.0, fence:).acquire
        Success("done")
      end
    end.new

    result = adapter(delegating, the_signal: mine).execute(city: "Paris")

    expect(result.content).to eq("done")
    expect(outcomes).to eq([true])
    expect(chat.reload.messages.where(content: "side effect from Paris")).to be_present
  end

  describe "propagation (design §3.3)" do
    it "flips the chat blocked and markers-halts when a descendant suspended" do
      outcome    = ReAct::Domain::RunOutcome::Suspended.new(
        chat_id: chat.id, reason: :awaiting_confirmation, pending_chat_id: chat.id + 1
      )
      suspending = Class.new(port_class) do
        define_method(:call) { |context:, **_args| Success(outcome) } # rubocop:disable Lint/UnusedBlockArgument
      end.new

      result = adapter(suspending).execute(city: "Paris")

      expect(chat.reload.status).to eq("blocked")
      expect(result.content).to include("suspended")
      expect(outcomes).to eq([nil])
    end

    it "flips the chat awaiting_input when the tool suspended the chat itself" do
      outcome    = ReAct::Domain::RunOutcome::Suspended.new(
        chat_id: chat.id, reason: :awaiting_input, pending_chat_id: chat.id
      )
      suspending = Class.new(port_class) do
        define_method(:call) { |context:, **_args| Success(outcome) } # rubocop:disable Lint/UnusedBlockArgument
      end.new

      result = adapter(suspending).execute(city: "Paris")

      expect(chat.reload.status).to eq("awaiting_input")
      expect(result.content).to include("awaiting user input")
      expect(outcomes).to eq([nil])
    end

    it "does not wrap delegation ports in the step timeout" do
      delegating = Class.new(port_class) do
        def delegation? = true
      end.new
      expect(Timeout).not_to receive(:timeout)

      adapter(delegating).execute(city: "Paris")
    end
  end
end
