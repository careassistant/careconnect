# ReAct v2 Phase 4 — Delegation & Cascade Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver the multi-agent half of the ReAct v2 spec — delegation trees (`AgentTool`), suspension cascade (`blocked`), decision descent/resume (`route_decision` + `ApplyDecision`), elicitation (`AskUserTool`), the agent-definitions DSL + Agent Registry + `ReAct.compose`, and lifecycle guards (TTL sweeper, fence cleanup).

**Architecture:** Cascade reuses the Phase 3 marker mechanics — a child's `Suspended` outcome propagates through one new adapter branch that parks the parent (`blocked!` + unstamped marker row), and `RunAgent`'s existing checkpoint ⑤ carries it to the root. Descent is recursive replay: `route_decision` re-executes the frozen pending delegation ToolCall one level at a time, landing on existing children via `spawning_tool_call`; at the `awaiting_*` leaf, `ApplyDecision` stamps the marker row (approve executes frozen args, deny/answer stamp text). The DSL registers definition classes into a name→class registry used only for composition; persistence keeps the Phase 3 class-name convention.

**Tech Stack:** Rails 7, ruby_llm 1.14.1 (`acts_as_chat`), dry-monads/dry-struct/dry-types/dry-validation/dry-container, GoodJob, Redis, RSpec + VCR (Mistral).

**Authority:** `docs/re_act/re_act_specification_v2.md` (spec v2.2) wins on semantics; `docs/superpowers/specs/2026-07-06-re-act-v2-phase-4-design.md` wins on packaging. Read both before starting.

## Global Constraints

- Every Ruby command through RVM: `rtk proxy with-rvm bin/rspec …`, `rtk proxy with-rvm bin/rubocop …`.
- **No git commits without explicit user confirmation in the session** (repo rule). Commit steps below are staged for when the user says go; never auto-commit.
- Freeze constant values; prefer symbols for default hash values (project CLAUDE.md).
- `domain/` stays pure: no ActiveRecord/ruby_llm/Redis imports (opaque `Types::Any` references are fine).
- Stage gates: the full ReAct suite (`rtk proxy with-rvm bin/rspec spec/domains/re_act`) must be green at the end of each stage (Tasks 8, 12, 16, 19). No migrations this phase — the Assistant suite is untouched by design.
- Run `rtk proxy with-rvm bin/rubocop <changed files>` at the end of every task; fix offenses.
- Existing Phase 2/3 specs are contracts: do not change their assertions except where a task explicitly says so (Task 10 removes the `route_decision` NotImplementedError pin).

---

## Stage 4a — Delegation & cascade (up)

### Task 1: Domain port additions — `ToolContext#tool_call`/`#run_at`, `Tool#delegation?`, `InterruptSignal#run_at`

**Files:**
- Modify: `app/domains/re_act/services/domain/ports/tool_context.rb`
- Modify: `app/domains/re_act/services/domain/ports/tool.rb`
- Modify: `app/domains/re_act/services/domain/ports/interrupt_signal.rb`
- Test: `spec/domains/re_act/domain/ports_spec.rb` (extend)

**Interfaces:**
- Produces: `ToolContext.new(chat:, user:, agent_name:, depth:, tool_call: nil, run_at: nil)` — `tool_call` is an opaque reference (the executing `ReAct::ToolCall` row), `run_at` the fence token a delegation inherits.
- Produces: `Ports::Tool#delegation?` → `false` default; `AgentTool` overrides to `true` (Task 6). The adapter consults it for the timeout exemption (Task 3).
- Produces: `Ports::InterruptSignal#run_at` (abstract) — both `AtomicSignal` and `RedisFenceSignal` already expose `attr_reader :run_at`, so this only documents the contract.

- [ ] **Step 1: Extend the ports spec with failing examples**

Add to `spec/domains/re_act/domain/ports_spec.rb` (inside the existing describe blocks for `ToolContext` and `Tool`):

```ruby
# In the ToolContext describe block:
it "defaults tool_call and run_at to nil" do
  context = described_class.new(chat: :chat, user: :user, agent_name: "a", depth: 0)
  expect(context.tool_call).to be_nil
  expect(context.run_at).to be_nil
end

it "carries an opaque tool_call and a float run_at" do
  context = described_class.new(
    chat: :chat, user: :user, agent_name: "a", depth: 0, tool_call: :row, run_at: 12.5
  )
  expect(context.tool_call).to eq(:row)
  expect(context.run_at).to eq(12.5)
end

# In the Tool describe block:
it "answers delegation? false by default" do
  expect(ReAct::Domain::Ports::Tool.new.delegation?).to be(false)
end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/domain/ports_spec.rb`
Expected: FAIL — `Dry::Struct::Error` (unexpected keys) and `NoMethodError: delegation?`.

- [ ] **Step 3: Implement**

`tool_context.rb` — add two attributes:

```ruby
class ToolContext < Dry::Struct
  attribute :chat, Types::Any
  attribute :user, Types::Any
  attribute :agent_name, Types::NonBlank
  attribute :depth, Types::Depth
  # Loop plumbing (design §3.1): the executing ToolCall row (opaque, like
  # chat/user) and the fence token a delegation must inherit.
  attribute :tool_call, Types::Any.optional.default(nil)
  attribute :run_at, Types::Coercible::Float.optional.default(nil)
end
```

`tool.rb` — add below `confirmable?`:

```ruby
# true ⇒ this tool runs a whole sub-agent (AgentTool). The adapter exempts
# delegations from step_timeout — the child has its own budget guards.
def delegation? = false
```

`interrupt_signal.rb` — add below `acquire`:

```ruby
# The fencing token this signal was constructed with; delegations inherit
# it so one root-scoped fence governs the whole tree (spec §8.2).
def run_at = raise NotImplementedError
```

- [ ] **Step 4: Run to verify pass, then the whole domain suite**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/domain`
Expected: PASS.

- [ ] **Step 5: Rubocop + commit (with user go-ahead)**

```bash
rtk git add app/domains/re_act/services/domain spec/domains/re_act/domain
rtk git commit -m "✨ ReAct 4a: ToolContext tool_call/run_at, Tool#delegation? port additions"
```

---

### Task 2: Current-ToolCall capture — session `on_tool_call` + adapter context

**Files:**
- Modify: `app/domains/re_act/services/infrastructure/llm/acts_as_chat_session.rb`
- Modify: `app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb`
- Test: `spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`, `spec/domains/re_act/infrastructure/acts_as_chat_session_spec.rb` (extend)

**Interfaces:**
- Consumes: `ToolContext` attrs from Task 1.
- Produces: `RubyLLMToolAdapter.new(port, chat:, policy:, gate:, signal:, breaker:, projection:, on_outcome:, current_tool_call_id: -> {})` — new keyword, a callable returning the in-flight LLM tool-call id (String) or nil. The adapter resolves the row via `ReAct::ToolCall.find_by(tool_call_id:)` and builds `ToolContext` with `tool_call:` and `run_at: @signal.run_at`.
- Background: the Phase 0 spike (Q4, `2026-07-05-re-act-v2-implementation-design.md` §Spike Findings) proved `on_tool_call` fires before `execute` and the row is persisted and findable by then.

- [ ] **Step 1: Failing adapter spec**

In `ruby_llm_tool_adapter_spec.rb`, add an example (reuse the file's existing stub-port/adapter builder pattern; pass `current_tool_call_id: -> { "llm-id-1" }` when constructing):

```ruby
it "builds the ToolContext with the resolved ToolCall row and the signal's run_at" do
  captured = nil
  port = stub_port(call: ->(context:, **) { captured = context; Dry::Monads::Success("ok") })
  tool_call_row = instance_double(ReAct::ToolCall)
  allow(ReAct::ToolCall).to receive(:find_by).with(tool_call_id: "llm-id-1").and_return(tool_call_row)

  build_adapter(port, current_tool_call_id: -> { "llm-id-1" }).execute(city: "Paris")

  expect(captured.tool_call).to eq(tool_call_row)
  expect(captured.run_at).to eq(signal.run_at)
end
```

Adapt `stub_port`/`build_adapter` to this spec file's actual helper names — read the file first; if it constructs adapters inline, add the keyword there and mirror the surrounding style.

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`
Expected: FAIL — unknown keyword `current_tool_call_id`.

- [ ] **Step 3: Implement adapter side**

In `ruby_llm_tool_adapter.rb`:

```ruby
def initialize(port, chat:, policy:, gate:, signal:, breaker:, projection:, on_outcome:,
               current_tool_call_id: -> {})
  super()
  @port                 = port
  @chat                 = chat
  @policy               = policy
  @gate                 = gate
  @signal               = signal
  @breaker              = breaker
  @projection           = projection
  @on_outcome           = on_outcome
  @current_tool_call_id = current_tool_call_id
end
```

```ruby
def tool_context
  Domain::Ports::ToolContext.new(
    chat: @chat, user: @chat.account, agent_name: @chat.agent.to_s, depth: @chat.depth,
    tool_call: resolve_tool_call, run_at: @signal.run_at
  )
end

def resolve_tool_call
  llm_id = @current_tool_call_id.call
  llm_id && ReAct::ToolCall.find_by(tool_call_id: llm_id)
end
```

- [ ] **Step 4: Failing session spec + session side**

In `acts_as_chat_session_spec.rb` add:

```ruby
it "registers an on_tool_call capture and hands the reader to each adapter" do
  expect(chat).to have_received(:on_tool_call)  # adapt to the file's stub style
end
```

(Read the session spec's existing chat-double setup; the assertion is that `wire!` calls `chat.on_tool_call` and that adapters are constructed with a `current_tool_call_id` callable — an `instance_double` expectation on `RubyLLMToolAdapter.new` receiving the keyword also works.)

Implement in `acts_as_chat_session.rb`:

```ruby
def wire!
  @chat.with_instructions(Application::Prompt.system_for(@config)) if needs_instructions?
  @chat.on_tool_call { |tool_call| @current_tool_call_id = tool_call.id }
  @chat.with_tools(*adapters, replace: true)
  @chat.on_end_message { |message| stamp_tool_success(message) }
end
```

and in `adapters`, add the keyword:

```ruby
Tools::RubyLLMToolAdapter.new(
  port,
  chat: @chat,
  policy: @config.policy,
  gate: @gate,
  signal: @signal,
  breaker: @breaker,
  projection: @projection,
  on_outcome: method(:record_outcome),
  current_tool_call_id: -> { @current_tool_call_id }
)
```

- [ ] **Step 5: Run both spec files + rubocop**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb spec/domains/re_act/infrastructure/acts_as_chat_session_spec.rb`
Expected: PASS (existing examples stay green — the new keyword has a nil-returning default).

- [ ] **Step 6: Commit (with user go-ahead)**

```bash
rtk git add app/domains/re_act/services/infrastructure spec/domains/re_act/infrastructure
rtk git commit -m "✨ ReAct 4a: adapter resolves its own ToolCall row via on_tool_call capture"
```

---

### Task 3: Adapter propagate branch + delegation timeout exemption

**Files:**
- Modify: `app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb`
- Test: `spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb` (extend)

**Interfaces:**
- Consumes: `Tool#delegation?` (Task 1); `Domain::RunOutcome::Suspended`.
- Produces: a port returning `Success(RunOutcome::Suspended)` parks the executing chat — `blocked!` when `pending_chat_id != chat.id`, `awaiting_input!` when the pending chat is itself — and halts with a **nil outcome** (marker row; projection keeps the Action pending). Ports with `delegation? == true` run outside `Timeout`.

- [ ] **Step 1: Failing specs**

```ruby
describe "propagation (design §3.3)" do
  it "flips the chat blocked and markers-halts when a descendant suspended" do
    outcome = ReAct::Domain::RunOutcome::Suspended.new(
      chat_id: 1, reason: :awaiting_confirmation, pending_chat_id: 999
    )
    port = stub_port(call: ->(**) { Dry::Monads::Success(outcome) })

    build_adapter(port).execute(goal: "x")

    expect(chat).to have_received(:blocked!)
    expect(outcomes).to eq([nil])            # marker — tool_success stays unstamped
  end

  it "flips the chat awaiting_input when the tool suspended the chat itself" do
    outcome = ReAct::Domain::RunOutcome::Suspended.new(
      chat_id: 1, reason: :awaiting_input, pending_chat_id: chat.id
    )
    port = stub_port(call: ->(**) { Dry::Monads::Success(outcome) })

    build_adapter(port).execute(question: "which?")

    expect(chat).to have_received(:awaiting_input!)
    expect(outcomes).to eq([nil])
  end

  it "does not wrap delegation ports in the step timeout" do
    port = stub_port(delegation?: true, call: ->(**) { Dry::Monads::Success("ok") })
    expect(Timeout).not_to receive(:timeout)

    build_adapter(port).execute(goal: "x")
  end
end
```

(Again: adapt helper names to the file. `outcomes` is whatever array the file's `on_outcome` collector pushes into.)

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`
Expected: FAIL — no `blocked!` call; `Timeout` received.

- [ ] **Step 3: Implement**

Replace `run_port` and add the two private methods:

```ruby
def run_port(args)
  result = execute_port(args)
  case result
  in Success(Domain::RunOutcome::Suspended => outcome) then propagate_halt(outcome)
  in Success(payload) then success_halt(payload)
  in Failure[_, message] then failure_halt(message.to_s)
  end
rescue Timeout::Error
  failure_halt("tool '#{name}' timed out after #{@policy.step_timeout}s")
end

# Delegations run un-timed: a child run legitimately outlasts one tool-call
# budget and carries its own max_steps/breaker guards (design §3.3).
def execute_port(args)
  return @port.call(context: tool_context, **args) if @port.delegation?

  Timeout.timeout(@policy.step_timeout) { @port.call(context: tool_context, **args) }
end

# A suspension below is an unfinished action, not feedback (spec §7.2): park
# this chat and leave the Action pending via the nil-outcome marker — the
# exact mechanics of the gate's park.
def propagate_halt(outcome)
  if outcome.pending_chat_id == @chat.id
    @chat.awaiting_input!
    marker_halt("awaiting user input")
  else
    @chat.blocked!
    marker_halt("delegation to '#{name}' suspended — a human is needed upstream")
  end
end
```

- [ ] **Step 4: Run + rubocop + commit (with user go-ahead)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`
Expected: PASS.

```bash
rtk git add app/domains/re_act/services/infrastructure/tools spec/domains/re_act/infrastructure
rtk git commit -m "✨ ReAct 4a: propagate branch — child suspension parks the parent via marker halt"
```

---

### Task 4: `ReAct::Agents::Registry` (name → definition class)

**Files:**
- Create: `app/domains/re_act/services/agents/registry.rb`
- Test: `spec/domains/re_act/agents/registry_spec.rb`

**Interfaces:**
- Produces: class-level API — `Registry.register(name, klass)`, `.resolve(name)` (raises `KeyError` on unknown), `.description_for(name)` (→ `klass.config.description`), `.names`, `.unregister(name)`, `.reset!`, and `Registry::DuplicateName`. Re-registering the **same class name** is idempotent (Zeitwerk reload safety); a different class under a taken name raises.
- Note: `lint!` arrives in Task 14. This registry serves composition only — `Agents::Resolver` (persistence) is untouched.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Agents::Registry do
  let(:definition) do
    Class.new do
      def self.name = "TempAgents::Alpha"
      def self.config = Struct.new(:description).new("does alpha things")
    end
  end

  after { described_class.unregister("alpha") }

  it "registers and resolves a definition by name" do
    described_class.register("alpha", definition)
    expect(described_class.resolve(:alpha)).to eq(definition)
    expect(described_class.names).to include("alpha")
  end

  it "answers description_for from the definition's config" do
    described_class.register("alpha", definition)
    expect(described_class.description_for(:alpha)).to eq("does alpha things")
  end

  it "raises KeyError for an unknown name" do
    expect { described_class.resolve("nope") }.to raise_error(KeyError, /no agent registered/)
  end

  it "raises DuplicateName when a different class takes a registered name" do
    other = Class.new { def self.name = "TempAgents::Beta" }
    described_class.register("alpha", definition)
    expect { described_class.register("alpha", other) }
      .to raise_error(described_class::DuplicateName)
  end

  it "allows the same class name to re-register (code reload)" do
    described_class.register("alpha", definition)
    reloaded = Class.new { def self.name = "TempAgents::Alpha" }
    expect { described_class.register("alpha", reloaded) }.not_to raise_error
    expect(described_class.resolve("alpha")).to eq(reloaded)
  end
end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/registry_spec.rb`
Expected: FAIL — uninitialized constant.

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Agents
    # The Agent Registry (spec §4.5, design §5.2): DSL name → definition
    # class. Serves composition only — sub_agent resolution, slot-3
    # descriptions, ReAct.compose. Persistence recovery stays with
    # Agents::Resolver (chats.agent stores a class name).
    class Registry
      DuplicateName = Class.new(StandardError)

      class << self
        def register(name, klass)
          key      = name.to_s
          existing = catalog[key]
          if existing && existing.name != klass.name
            raise DuplicateName, "agent '#{key}' is already registered to #{existing.name}"
          end

          catalog[key] = klass
        end

        def resolve(name)
          catalog.fetch(name.to_s) { raise KeyError, "no agent registered as '#{name}'" }
        end

        def description_for(name) = resolve(name).config.description

        def names = catalog.keys

        def unregister(name) = catalog.delete(name.to_s)

        def reset! = catalog.clear

        private

        def catalog = @catalog ||= {}
      end
    end
  end
end
```

- [ ] **Step 4: Run + rubocop + commit (with user go-ahead)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/registry_spec.rb`
Expected: PASS.

```bash
rtk git add app/domains/re_act/services/agents spec/domains/re_act/agents
rtk git commit -m "✨ ReAct 4a: Agent Registry — name → definition class catalog"
```

---

### Task 5: `ReAct::Chat` pending helpers + `IN_FLIGHT`

**Files:**
- Modify: `app/domains/re_act/models/chat.rb`
- Test: `spec/domains/re_act/models/chat_spec.rb` (extend)

**Interfaces:**
- Produces: `Chat::IN_FLIGHT` (frozen `%w[pending running blocked awaiting_confirmation awaiting_input paused]`), `Chat#pending_marker` (the unstamped `:tool` message — `tool_success` nil — latest by id), `Chat#pending_tool_call` (its `parent_tool_call`). Used by `AgentTool` (Task 6), `ApplyDecision` (Task 9), `route_decision` (Task 10), facade enrichment (Task 7).

- [ ] **Step 1: Failing spec**

Add to `chat_spec.rb` (reuse its existing chat factory/creation idiom — read the file; chats there are created with `account`, `goal`, etc.):

```ruby
describe "#pending_marker / #pending_tool_call" do
  it "returns the latest unstamped tool message and its tool call" do
    message   = chat.messages.create!(role: "assistant", content: "calling archive")
    tool_call = message.tool_calls.create!(tool_call_id: "tc-1", name: "archive_city",
      arguments: {"city" => "Berlin"})
    marker = chat.messages.create!(role: "tool", content: "awaiting confirmation",
      assistant_tool_call_id: tool_call.id, tool_success: nil)
    chat.messages.create!(role: "tool", content: "done", tool_success: true)

    expect(chat.pending_marker).to eq(marker)
    expect(chat.pending_tool_call).to eq(tool_call)
  end

  it "returns nil when every tool message is stamped" do
    chat.messages.create!(role: "tool", content: "done", tool_success: true)
    expect(chat.pending_marker).to be_nil
    expect(chat.pending_tool_call).to be_nil
  end
end
```

- [ ] **Step 2: Run to verify failure, implement, re-run**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/models/chat_spec.rb`

Implement in `chat.rb` (constants next to `RESUMABLE`; methods next to `resumable?`):

```ruby
IN_FLIGHT = %w[pending running blocked awaiting_confirmation awaiting_input paused].freeze
```

```ruby
# The unstamped :tool marker row — the pending action awaiting a human:
# a gate suspension, an ask_user question, or an in-flight delegation.
def pending_marker = messages.where(role: "tool", tool_success: nil).order(:id).last

def pending_tool_call = pending_marker&.parent_tool_call
```

Expected: PASS.

- [ ] **Step 3: Rubocop + commit (with user go-ahead)**

```bash
rtk git add app/domains/re_act/models spec/domains/re_act/models
rtk git commit -m "✨ ReAct 4a: Chat pending_marker/pending_tool_call + IN_FLIGHT"
```

---

### Task 6: `AgentTool` — delegation

**Files:**
- Create: `app/domains/re_act/services/infrastructure/tools/agent_tool.rb`
- Test: `spec/domains/re_act/infrastructure/agent_tool_spec.rb`

**Interfaces:**
- Consumes: `Registry` (Task 4), `Chat::IN_FLIGHT` (Task 5), `ToolContext#tool_call/#run_at` (Task 1), `Domain::RunOutcome`, `Domain::Errors::ConcurrentDelegation`, `Container[:projection]`.
- Produces: `AgentTool.new(agent_ref:, description: nil, confirmable: false, registry: ReAct::Agents::Registry, runner: nil)`; `#name` = agent_ref string; `#delegation?` true; `#call(context:, goal:, decision: nil)` → `Success(String final answer)` | `Success(RunOutcome::Suspended)` | `Failure[:tool_error, "sub-agent failed (reason): msg"]`. `runner` is injectable (anything responding to `call(chat:, run_at:, decision:)`); defaults to `Application::RunAgent.new` lazily.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Tools::AgentTool do
  include Dry::Monads[:result]

  let(:account) { create(:account) }
  let(:parent) do
    ReAct::Chat.create!(account:, agent: "ReActDemo::DemoAgent", goal: "parent goal",
      depth: 0, status: :running)
  end
  let(:tool_call) do
    message = parent.messages.create!(role: "assistant", content: "delegating")
    message.tool_calls.create!(tool_call_id: "tc-del-1", name: "demo",
      arguments: {"goal" => "child goal"})
  end
  let(:context) do
    ReAct::Domain::Ports::ToolContext.new(
      chat: parent, user: account, agent_name: parent.agent, depth: 0,
      tool_call:, run_at: 1.0
    )
  end

  def tool(runner:)
    described_class.new(agent_ref: :demo, runner:)
  end

  def completed_for(chat_id) = Success(ReAct::Domain::RunOutcome::Completed.new(chat_id:))

  it_behaves_like "a ReAct tool port" do
    let(:tool) { described_class.new(agent_ref: :demo) }
    let(:tool_context) { context }
  end

  it "is a delegation and is not confirmable by default" do
    subject = described_class.new(agent_ref: :demo)
    expect(subject.delegation?).to be(true)
    expect(subject.confirmable?).to be(false)
    expect(described_class.new(agent_ref: :demo, confirmable: true).confirmable?).to be(true)
  end

  it "takes its description from the registry, overridable per composition" do
    expect(described_class.new(agent_ref: :demo).description)
      .to eq(ReActDemo::DemoAgent.config.description)
    expect(described_class.new(agent_ref: :demo, description: "custom").description).to eq("custom")
  end

  describe "#call" do
    it "spawns the child chat keyed by spawning_tool_call and runs it" do
      seen = nil
      runner = lambda do |chat:, run_at:, decision:|
        seen = {chat:, run_at:, decision:}
        chat.messages.create!(role: "assistant", content: "child answer")
        completed_for(chat.id)
      end

      result = tool(runner:).call(context:, goal: "child goal")

      child = ReAct::Chat.find_by(spawning_tool_call_id: tool_call.id)
      expect(child.parent).to eq(parent)
      expect(child.agent).to eq("ReActDemo::DemoAgent")
      expect(child.goal).to eq("child goal")
      expect(child.depth).to eq(1)
      expect(child.account).to eq(account)
      expect(seen).to eq(chat: child, run_at: 1.0, decision: nil)
      expect(result).to eq(Success("child answer"))
    end

    it "finds the existing child on re-invocation (resume descent is idempotent)" do
      runner = lambda do |chat:, **|
        chat.messages.create!(role: "assistant", content: "done") if chat.messages.none? { |m| m.role == "assistant" }
        completed_for(chat.id)
      end
      subject = tool(runner:)

      subject.call(context:, goal: "child goal")
      expect { subject.call(context:, goal: "child goal") }
        .not_to change(ReAct::Chat, :count)
    end

    it "returns the Suspended outcome untouched (the propagate signal)" do
      suspended = ReAct::Domain::RunOutcome::Suspended.new(
        chat_id: parent.id, reason: :awaiting_confirmation, pending_chat_id: 42
      )
      result = tool(runner: ->(**) { Success(suspended) }).call(context:, goal: "child goal")
      expect(result).to eq(Success(suspended))
    end

    it "maps a child hard failure to a tool_error observation" do
      result = tool(runner: ->(**) { Failure[:max_depth, "too deep"] })
        .call(context:, goal: "child goal")
      expect(result).to eq(Failure[:tool_error, "sub-agent failed (max_depth): too deep"])
    end

    it "raises ConcurrentDelegation when another child is already in flight" do
      other_call = parent.messages.create!(role: "assistant", content: "other")
        .tool_calls.create!(tool_call_id: "tc-other", name: "demo", arguments: {})
      ReAct::Chat.create!(account:, agent: "ReActDemo::DemoAgent", goal: "other",
        parent:, spawning_tool_call: other_call, depth: 1, status: :running)

      expect { tool(runner: ->(**) { completed_for(1) }).call(context:, goal: "child goal") }
        .to raise_error(ReAct::Domain::Errors::ConcurrentDelegation)
    end
  end
end
```

Note: this spec relies on `ReActDemo::DemoAgent` being registered under `"demo"` — that registration is added in this task (step 3) so the spec can run; the demo orchestrator arrives in Task 8.

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/agent_tool_spec.rb`
Expected: FAIL — uninitialized constant `AgentTool`.

- [ ] **Step 3: Implement + register the demo agent**

`agent_tool.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Tools
      # Delegation (spec §7.2): a whole sub-agent behind the tool port. Built
      # from a registry name — resolution is lazy (call time), so load order
      # is irrelevant and one registered agent serves under many
      # orchestrators. decision is never LLM-authored (absent from the
      # schema); route_decision passes it when replaying the delegation
      # during a descent (spec §7.3).
      class AgentTool < Domain::Ports::Tool
        include Dry::Monads[:result]

        SCHEMA = {
          goal: {
            type: :string,
            description: "The complete, self-contained goal for the sub-agent — it sees nothing else",
            required: true
          }
        }.freeze

        def initialize(agent_ref:, description: nil, confirmable: false,
                       registry: ReAct::Agents::Registry, runner: nil)
          super()
          @agent_ref            = agent_ref.to_s
          @description_override = description
          @confirmable          = confirmable
          @registry             = registry
          @runner               = runner
        end

        def name = @agent_ref

        def description = @description_override || @registry.description_for(@agent_ref)

        def schema = SCHEMA

        def confirmable? = @confirmable

        def delegation? = true

        def call(context:, goal:, decision: nil)
          definition = @registry.resolve(@agent_ref)
          child      = find_or_spawn(context, goal, definition)

          case runner.call(chat: child, run_at: context.run_at, decision:)
          in Success(Domain::RunOutcome::Completed) then Success(marshal(child))
          in Success(Domain::RunOutcome::Suspended => outcome) then Success(outcome)
          in Failure[reason, message] then Failure[:tool_error, "sub-agent failed (#{reason}): #{message}"]
          end
        end

        private

        def runner = @runner ||= Application::RunAgent.new

        # Idempotent by spawning_tool_call — a resume descent MUST land on
        # the existing child (spec §7.2).
        def find_or_spawn(context, goal, definition)
          existing = Chat.find_by(spawning_tool_call_id: context.tool_call.id)
          return existing if existing

          ensure_sequential!(context.chat)
          Chat.create!(
            parent: context.chat,
            spawning_tool_call: context.tool_call,
            account: context.chat.account,
            agent: definition.name,
            goal:,
            depth: context.chat.depth + 1,
            status: :pending
          ).tap { |chat| chat.with_model(definition.config.model) }
        end

        # Sequential-delegation invariant (spec §7.1): at most one child in
        # flight — what keeps pendings singular and the descent single-path.
        def ensure_sequential!(parent)
          return unless parent.sub_chats.where(status: Chat::IN_FLIGHT).exists?

          raise Domain::Errors::ConcurrentDelegation,
            "chat #{parent.id} already has a delegation in flight"
        end

        # §10.4: the child's final answer becomes the parent's observation.
        # data marshalling joins Phase 5 with output_schema wiring — without
        # schemas a child's data is always empty.
        def marshal(child)
          Container[:projection].from(child).final_answer&.text.to_s
        end
      end
    end
  end
end
```

Append to `spec/support/re_act_demo.rb` (bottom of the module, after `DemoAgent`):

```ruby
ReAct::Agents::Registry.register(:demo, DemoAgent)
```

- [ ] **Step 4: Run + rubocop + commit (with user go-ahead)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/agent_tool_spec.rb spec/domains/re_act`
Expected: PASS (whole ReAct suite — the registration must not disturb Phase 3 specs).

```bash
rtk git add app/domains/re_act/services/infrastructure/tools spec/domains/re_act spec/support/re_act_demo.rb
rtk git commit -m "✨ ReAct 4a: AgentTool — find_or_spawn delegation with cascade signal"
```

---

### Task 7: Envelope enrichment — chain / pending_tool / pending_args / question

**Files:**
- Modify: `app/domains/re_act/services/application/envelope_builder.rb`
- Modify: `app/domains/re_act/re_act.rb`
- Test: `spec/domains/re_act/application/envelope_builder_spec.rb`, `spec/domains/re_act/facade_spec.rb` (extend)

**Interfaces:**
- Produces: `EnvelopeBuilder#call(result, chat_id:, final_answer: nil, pending: nil)` — `pending` is `{chain: [String], pending_tool: String|nil, pending_args: Hash|nil}` (args string-keyed, straight from the ToolCall row). Enriched envelopes:
  - `awaiting_confirmation`: message `"a → b wants to run tool({...})"`, data + `chain`, `pending_tool`, `pending_args`.
  - `awaiting_input`: message = the question; data + `chain`, `question`; options built from the `ask_user` args' `"options"` labels (label == value), else `[]`.
  - Without `pending` (nil): behavior byte-for-byte as Phase 3 (existing specs must stay green).
- Produces: facade-private `pending_context_for(result)` and `chain_for(chat)` (config names root→pending via `Container[:registry].agent_config_for`).

- [ ] **Step 1: Failing builder specs**

Add to `envelope_builder_spec.rb`:

```ruby
describe "pending enrichment (design §3.4)" do
  let(:pending_confirmation) do
    {chain: %w[demo_orchestrator demo], pending_tool: "archive_city",
     pending_args: {"city" => "Berlin"}}
  end

  it "enriches awaiting_confirmation with chain, pending tool and args" do
    outcome = suspended_outcome(reason: :awaiting_confirmation, pending_chat_id: 9)
    envelope = builder.call(Success(outcome), chat_id: 1, pending: pending_confirmation).to_h

    expect(envelope[:chain]).to eq(%w[demo_orchestrator demo])
    expect(envelope[:pending_tool]).to eq("archive_city")
    expect(envelope[:pending_args]).to eq({"city" => "Berlin"})
    expect(envelope[:message]).to eq(
      %(demo_orchestrator → demo wants to run archive_city({"city":"Berlin"}))
    )
    expect(envelope[:options].map { |option| option[:value] }).to eq(%w[approve deny])
  end

  it "enriches awaiting_input with the question and model-proposed options" do
    outcome = suspended_outcome(reason: :awaiting_input, pending_chat_id: 9)
    pending = {chain: %w[asker], pending_tool: "ask_user",
               pending_args: {"question" => "Which city?", "options" => %w[Paris Berlin]}}

    envelope = builder.call(Success(outcome), chat_id: 1, pending:).to_h

    expect(envelope[:question]).to eq("Which city?")
    expect(envelope[:message]).to eq("Which city?")
    expect(envelope[:chain]).to eq(%w[asker])
    expect(envelope[:options]).to eq([
      {label: "Paris", value: "Paris"}, {label: "Berlin", value: "Berlin"}
    ])
  end

  it "keeps the Phase 3 shape when no pending context is given" do
    outcome = suspended_outcome(reason: :awaiting_confirmation, pending_chat_id: 9)
    envelope = builder.call(Success(outcome), chat_id: 1).to_h
    expect(envelope[:message]).to eq("Awaiting confirmation")
    expect(envelope).not_to have_key(:chain)
  end
end
```

(Use the file's existing helpers for `builder` / building `Suspended` outcomes; add a `suspended_outcome` helper if none exists.)

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/envelope_builder_spec.rb`
Expected: FAIL — unknown keyword `pending`.

- [ ] **Step 3: Implement the builder**

In `envelope_builder.rb`, change the signature and the suspended path:

```ruby
def call(result, chat_id:, final_answer: nil, pending: nil)
  case result
  in Success(Domain::RunOutcome::Completed => outcome)
    build(:completed, final_answer.to_s, chat_id: outcome.chat_id)
  in Success(Domain::RunOutcome::Suspended => outcome)
    suspended(outcome, pending)
  in Failure[:closed, message]
    build(:closed, message, chat_id:)
  in Failure[:interrupted, SUPERSEDED_MESSAGE]
    build(:halted, SUPERSEDED_MESSAGE, chat_id:, reason: :superseded)
  in Failure[:interrupted, message]
    build(:halted, message, chat_id:)
  in Failure[reason, message]
    build(:failed, message, chat_id:, reason:, details: message)
  end
end

private

def suspended(outcome, pending)
  data                   = {chat_id: outcome.chat_id}
  data[:pending_chat_id] = outcome.pending_chat_id if outcome.pending_chat_id
  data.merge!(pending_data(outcome.reason, pending)) if pending

  build(
    outcome.reason,
    suspension_message(outcome.reason, pending),
    options: suspension_options(outcome.reason, pending),
    **data
  )
end

def pending_data(reason, pending)
  case reason
  when :awaiting_confirmation
    {chain: pending[:chain], pending_tool: pending[:pending_tool],
     pending_args: pending[:pending_args]}
  when :awaiting_input
    {chain: pending[:chain], question: pending.dig(:pending_args, "question")}
  else
    {}
  end
end

def suspension_message(reason, pending)
  return SUSPENSION_MESSAGES.fetch(reason) unless pending

  case reason
  when :awaiting_confirmation
    "#{pending[:chain].join(" → ")} wants to run " \
      "#{pending[:pending_tool]}(#{pending[:pending_args].to_json})"
  when :awaiting_input
    pending.dig(:pending_args, "question") || SUSPENSION_MESSAGES.fetch(reason)
  else
    SUSPENSION_MESSAGES.fetch(reason)
  end
end

def suspension_options(reason, pending)
  case reason
  when :awaiting_confirmation then APPROVE_DENY
  when :awaiting_input then input_options(pending)
  when :paused then RESUME_CANCEL
  else [].freeze
  end
end

def input_options(pending)
  labels = pending&.dig(:pending_args, "options") || []
  labels.map { |label| Option.new(label: label.to_s, value: label.to_s) }
end
```

(Keep the existing `build` and constants; `options_for` is replaced by `suspension_options`.)

- [ ] **Step 4: Facade — failing spec then implementation**

Add to `facade_spec.rb` a pending-context example (create a parked chat with a marker the way Task 5's spec does, stub `Application::RunAgent` to return the `Suspended` outcome, assert the envelope carries `chain`/`pending_tool`/`pending_args`). Then implement in `re_act.rb`:

```ruby
def run(chat:, run_at:, decision: nil)
  result = Application::RunAgent.new.call(chat:, run_at:, decision:)
  Application::EnvelopeBuilder.new.call(
    result,
    chat_id: chat.root.id,
    final_answer: final_answer_for(result, chat),
    pending: pending_context_for(result)
  ).to_h
end
```

and in the private section:

```ruby
def pending_context_for(result)
  outcome = result.success? ? result.value! : nil
  return nil unless outcome.is_a?(Domain::RunOutcome::Suspended) && outcome.pending_chat_id

  pending   = Chat.find(outcome.pending_chat_id)
  tool_call = pending.pending_tool_call
  {
    chain: chain_for(pending),
    pending_tool: tool_call&.name,
    pending_args: tool_call&.arguments
  }
end

# Config names along the tree path, root → pending chat (spec §7.3 chain).
def chain_for(chat)
  chain = []
  node  = chat
  while node
    chain.unshift(Container[:registry].agent_config_for(node).name)
    node = node.parent
  end
  chain
end
```

- [ ] **Step 5: Run + rubocop + commit (with user go-ahead)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/envelope_builder_spec.rb spec/domains/re_act/facade_spec.rb`
Expected: PASS.

```bash
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct 4a: envelope enrichment — chain, pending tool/args, question"
```

---

### Task 8: ScriptedSession + demo orchestrator + cascade-up integration (stage 4a gate)

**Files:**
- Create: `spec/support/re_act_scripted.rb`
- Modify: `spec/support/re_act_demo.rb` (add `OrchestratorAgent`, register it)
- Create: `spec/domains/re_act/integration/cascade_spec.rb`

**Interfaces:**
- Produces: `ReActScripted::Session` — a real `Ports::ChatSession` that drives `RunAgent` offline. Scripts are keyed by **agent class name**; the turn cursor is the chat's assistant-message count (resume-safe). A `{tool:, args:}` turn persists the assistant message + ToolCall row and runs the **real** `RubyLLMToolAdapter` (so gate/propagate/breaker behavior is genuine); a `{final:}` turn persists a terminal assistant message. API: `Session.script(class_name, turns)`, `Session.reset!`, `Session.factory`.
- Produces: `ReActDemo::OrchestratorAgent` (pre-DSL, hand-written `.config` with `AgentTool.new(agent_ref: :demo)`), registered as `"demo_orchestrator"`.

- [ ] **Step 1: Write the scripted session support**

`spec/support/re_act_scripted.rb`:

```ruby
# frozen_string_literal: true

# Offline driver for ReAct integration specs: a real ChatSession that
# persists exactly what ruby_llm would — assistant + ToolCall rows, then the
# REAL RubyLLMToolAdapter execution and its :tool result row — without any
# LLM. Scripts are keyed by agent class name; the turn cursor is the chat's
# assistant-message count, so a resumed chat continues at the right turn.
module ReActScripted
  class Session < ReAct::Domain::Ports::ChatSession
    include Dry::Monads[:result]

    class << self
      def scripts = @scripts ||= {}

      # turns: array of {tool: "name", args: {"k" => "v"}} | {final: "text"}
      def script(agent_class_name, turns) = scripts[agent_class_name.to_s] = turns

      def reset! = scripts.clear

      def factory
        ->(chat, config:, gate:, signal:) { new(chat:, config:, gate:, signal:) }
      end
    end

    def initialize(chat:, config:, gate:, signal:)
      super()
      @chat   = chat
      @config = config
      @gate   = gate
      @signal = signal
    end

    def first_or_continue = step

    def continue = step

    private

    def step
      turns  = self.class.scripts.fetch(@chat.agent) { raise "no script for #{@chat.agent}" }
      cursor = @chat.messages.where(role: "assistant").count
      turn   = turns.fetch(cursor) { raise "script for #{@chat.agent} exhausted at turn #{cursor}" }

      case turn
      in {final: String => text} then @chat.messages.create!(role: "assistant", content: text)
      in {tool: String => tool_name, args: Hash => args} then run_tool(tool_name, args)
      end
      Success()
    end

    def run_tool(tool_name, args)
      message   = @chat.messages.create!(role: "assistant", content: "calling #{tool_name}")
      tool_call = message.tool_calls.create!(
        tool_call_id: "tc-#{SecureRandom.hex(4)}", name: tool_name, arguments: args
      )
      outcomes = []
      halt     = adapter_for(tool_name, tool_call, outcomes).execute(**args.symbolize_keys)
      @chat.messages.create!(
        role: "tool", content: halt.content.to_s,
        assistant_tool_call_id: tool_call.id, tool_success: outcomes.last
      )
    end

    def adapter_for(tool_name, tool_call, outcomes)
      port = @config.tools.find { |candidate| candidate.name == tool_name } ||
             raise("agent #{@chat.agent} has no tool '#{tool_name}'")
      ReAct::Infrastructure::Tools::RubyLLMToolAdapter.new(
        port,
        chat: @chat, policy: @config.policy, gate: @gate, signal: @signal,
        breaker: ReAct::Domain::FailureBreaker.new,
        projection: ReAct::Infrastructure::Persistence::TrajectoryProjection,
        on_outcome: ->(outcome) { outcomes << outcome },
        current_tool_call_id: -> { tool_call.tool_call_id }
      )
    end
  end
end
```

Verification note: `RubyLLM::Tool#halt` returns a `RubyLLM::Tool::Halt` with a `content` reader in ruby_llm 1.14.1 (`lib/ruby_llm/tool.rb`) — confirm with `rtk grep -rn "class Halt" ~/.rvm/gems/*/gems/ruby_llm-1.14.1/lib/ruby_llm/tool.rb` before relying on `halt.content`; adjust the reader if the gem differs.

- [ ] **Step 2: Add the orchestrator demo agent**

In `spec/support/re_act_demo.rb`, after `DemoAgent`:

```ruby
# Pre-DSL orchestrator (rewritten on the DSL in Phase 4c): delegates city
# work to DemoAgent through the registry.
class OrchestratorAgent
  def self.config
    @config ||= ReAct::Domain::AgentConfig.new(
      name: "demo_orchestrator",
      description: "Coordinates city work by delegating to the demo city-records agent",
      model: "mistral-small-latest",
      role_prompt: "You are an orchestrator. Delegate city-record work to your demo tool " \
                   "with a complete goal, then report the result.",
      elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
      tools: [ReAct::Infrastructure::Tools::AgentTool.new(agent_ref: :demo)],
      policy: ReAct::Domain::Policy.new(max_steps: 6)
    )
  end
end
```

and register it next to the existing registration:

```ruby
ReAct::Agents::Registry.register(:demo_orchestrator, OrchestratorAgent)
```

- [ ] **Step 3: Write the failing cascade integration spec**

`spec/domains/re_act/integration/cascade_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"
require "dry/container/stub"

RSpec.describe "ReAct cascade (offline)", type: :model do
  let(:account) { create(:account) }
  let(:fence) { ReAct::Application::Signals::AtomicSignal::Fence.new }

  before do
    ReActScripted::Session.reset!
    ReActDemo::ArchiveTool.reset!
    ReAct::Container.enable_stubs!
    ReAct::Container.stub(:session_factory, ReActScripted::Session.factory)
    ReAct::Container.stub(
      :signal_factory,
      # rubocop:disable Lint/UnusedBlockArgument -- keyword contract RunAgent invokes with
      lambda do |root_chat_id:, run_at:|
        ReAct::Application::Signals::AtomicSignal.new(run_at:, fence:)
      end
      # rubocop:enable Lint/UnusedBlockArgument
    )
  end

  after { ReAct::Container.unstub }

  def script_two_level_archive
    ReActScripted::Session.script("ReActDemo::OrchestratorAgent", [
      {tool: "demo", args: {"goal" => "Archive the city record for Berlin"}},
      {final: "Delegation complete: Berlin archived."}
    ])
    ReActScripted::Session.script("ReActDemo::DemoAgent", [
      {tool: "archive_city", args: {"city" => "Berlin"}},
      {final: "Archived Berlin."}
    ])
  end

  it "cascades a grandchild-level gate suspension to a root envelope (spec assert 7, up-leg)" do
    script_two_level_archive
    chat = ReAct.spawn(ReActDemo::OrchestratorAgent, goal: "Archive Berlin", account:)

    envelope = ReAct.run(chat:, run_at: 1.0)

    child = chat.sub_chats.sole
    expect(envelope[:status]).to eq(:awaiting_confirmation)
    expect(envelope[:chat_id]).to eq(chat.id)
    expect(envelope[:pending_chat_id]).to eq(child.id)
    expect(envelope[:chain]).to eq(%w[demo_orchestrator demo])
    expect(envelope[:pending_tool]).to eq("archive_city")
    expect(envelope[:pending_args]).to eq({"city" => "Berlin"})
    expect(envelope[:options].map { |option| option[:value] }).to eq(%w[approve deny])

    expect(chat.reload.status).to eq("blocked")
    expect(child.reload.status).to eq("awaiting_confirmation")
    expect(ReActDemo::ArchiveTool.invocations).to be_empty
    # Both the delegation Action (parent) and the gated Action (child) stay pending:
    expect(chat.pending_tool_call.name).to eq("demo")
    expect(child.pending_tool_call.name).to eq("archive_city")
  end
end
```

- [ ] **Step 4: Run to verify it fails, then debug to green**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/cascade_spec.rb`
Expected first: failures pointing at wiring gaps; iterate until PASS. This spec is the stage gate's teeth — it exercises Tasks 1–7 together.

- [ ] **Step 5: Stage 4a gate — the whole ReAct suite**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS, no exceptions.

- [ ] **Step 6: Rubocop + commit (with user go-ahead)**

```bash
rtk git add spec/support spec/domains/re_act/integration
rtk git commit -m "✅ ReAct 4a gate: offline two-level cascade — child gate parks the tree at the root"
```

---

## Stage 4b — Descent, ApplyDecision & AskUser

### Task 9: `ApplyDecision` — approve / deny / answer + marker stamping

**Files:**
- Create: `app/domains/re_act/services/application/apply_decision.rb`
- Modify: `app/domains/re_act/services/container.rb` (register `:decision_applier`)
- Test: `spec/domains/re_act/application/apply_decision_spec.rb`, `spec/domains/re_act/container_spec.rb` (extend)

**Interfaces:**
- Consumes: `Chat#pending_marker`/`#pending_tool_call` (Task 5), `ToolContext` (Task 1).
- Produces: `ApplyDecision::APPROVE = "approve"`, `ApplyDecision::EXPIRE = "__expired__"` (both frozen), `#call(chat:, decision:, config:, run_at:)` → `Success()` | `Failure[:invalid_decision, msg]`, and `#stamp_pending(chat, content:, success:)` → same. All verbs end in a marker-row stamp (`update!(content:, tool_success:)`) — never a second row. Deny-by-default: only exactly `"approve"` executes; free text is appended to the denial.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::ApplyDecision do
  include Dry::Monads[:result]

  let(:account) { create(:account) }
  let(:config) { ReActDemo::DemoAgent.config }

  def parked_chat(status:, tool: "archive_city", args: {"city" => "Berlin"})
    chat = ReAct::Chat.create!(account:, agent: "ReActDemo::DemoAgent",
      goal: "archive Berlin", depth: 0, status:)
    message   = chat.messages.create!(role: "assistant", content: "calling #{tool}")
    tool_call = message.tool_calls.create!(tool_call_id: "tc-1", name: tool, arguments: args)
    chat.messages.create!(role: "tool", content: "awaiting confirmation for tool '#{tool}'",
      assistant_tool_call_id: tool_call.id, tool_success: nil)
    chat
  end

  before { ReActDemo::ArchiveTool.reset! }

  describe "approve" do
    it "executes the frozen args exactly as persisted and stamps success" do
      chat = parked_chat(status: :awaiting_confirmation)

      result = described_class.new.call(chat:, decision: "approve", config:, run_at: 2.0)

      expect(result).to be_success
      expect(ReActDemo::ArchiveTool.invocations).to eq([{city: "Berlin"}])
      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.tool_success).to be(true)
      expect(marker.content).to eq("archived Berlin")
      expect(chat.pending_marker).to be_nil
    end

    it "re-checks allowed? at execution time and stamps not-authorized instead" do
      forbidden = Class.new(ReAct::Domain::Ports::Tool) do
        include Dry::Monads[:result]
        def name = "archive_city"
        def description = "d"
        def schema = {}
        def allowed?(_context) = false
        def call(context:, **) = Success("should never run")
      end
      config = ReAct::Domain::AgentConfig.new(
        name: "t", description: "d", model: "m", role_prompt: "r",
        elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET, tools: [forbidden.new]
      )
      chat = parked_chat(status: :awaiting_confirmation)

      described_class.new.call(chat:, decision: "approve", config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.tool_success).to be(false)
      expect(marker.content).to include("not authorized")
    end
  end

  describe "deny (deny-by-default)" do
    it "stamps a denial for the reserved 'deny' value; the tool never runs" do
      chat = parked_chat(status: :awaiting_confirmation)

      described_class.new.call(chat:, decision: "deny", config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.tool_success).to be(false)
      expect(marker.content).to eq(%(User denied: archive_city({"city":"Berlin"})))
      expect(ReActDemo::ArchiveTool.invocations).to be_empty
    end

    it "appends free text so the model can steer its replan" do
      chat = parked_chat(status: :awaiting_confirmation)

      described_class.new.call(chat:, decision: "no, archive Paris instead", config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.content).to include("— no, archive Paris instead")
      expect(marker.tool_success).to be(false)
    end

    it "stamps the distinguishable expiry text for the EXPIRE decision" do
      chat = parked_chat(status: :awaiting_confirmation)

      described_class.new.call(chat:, decision: described_class::EXPIRE, config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.content).to match(/approval expired after/)
      expect(marker.tool_success).to be(false)
    end
  end

  describe "answer" do
    it "stamps the user's answer as the ask_user result" do
      chat = parked_chat(status: :awaiting_input, tool: "ask_user",
        args: {"question" => "Which city?"})

      described_class.new.call(chat:, decision: "Berlin", config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.content).to eq("Berlin")
      expect(marker.tool_success).to be(true)
    end
  end

  it "fails :invalid_decision when the chat has no pending marker" do
    chat = ReAct::Chat.create!(account:, agent: "ReActDemo::DemoAgent",
      goal: "g", depth: 0, status: :awaiting_confirmation)

    result = described_class.new.call(chat:, decision: "approve", config:, run_at: 2.0)
    expect(result.failure.first).to eq(:invalid_decision)
  end

  describe "#stamp_pending" do
    it "stamps the pending marker with arbitrary content" do
      chat = parked_chat(status: :blocked, tool: "demo", args: {"goal" => "child goal"})

      described_class.new.stamp_pending(chat, content: "child answer", success: true)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.content).to eq("child answer")
      expect(marker.tool_success).to be(true)
    end
  end
end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/apply_decision_spec.rb`
Expected: FAIL — uninitialized constant.

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

require "timeout"

module ReAct
  module Application
    # Applies a human decision to the pending chat (spec §7.3, design §4.2).
    # Three verbs — approve / deny / answer — all ending in a marker-row
    # stamp: the existing unstamped :tool message is updated in place, never
    # duplicated; once stamped it becomes the Observation on the next
    # projection, resolving the pending Action.
    class ApplyDecision
      include Dry::Monads[:result]

      APPROVE = "approve"
      EXPIRE  = "__expired__"

      def call(chat:, decision:, config:, run_at:)
        marker = chat.pending_marker
        return Failure[:invalid_decision, "no pending action on chat #{chat.id}"] unless marker

        case chat.status.to_s
        when "awaiting_input" then stamp(marker, decision.to_s, true)
        when "awaiting_confirmation" then confirm(chat, marker, decision, config, run_at)
        else Failure[:invalid_decision, "chat #{chat.id} is #{chat.status} — nothing to decide"]
        end
      end

      # Used by RunAgent's descent to record a completed/failed delegation.
      def stamp_pending(chat, content:, success:)
        marker = chat.pending_marker
        return Failure[:invalid_decision, "no pending action on chat #{chat.id}"] unless marker

        stamp(marker, content, success)
      end

      private

      def confirm(chat, marker, decision, config, run_at)
        return approve(chat, marker, config, run_at) if decision == APPROVE

        deny(marker, decision, config)
      end

      # Execute the persisted pending ToolCall with FROZEN args — the model
      # is never re-invoked between approval and execution (spec §9.2).
      # Authorization is re-checked here: a permission revoked while the
      # tree was parked still blocks (spec v2.2).
      def approve(chat, marker, config, run_at)
        tool_call = marker.parent_tool_call
        port      = config.tools.find { |candidate| candidate.name == tool_call.name }
        return stamp(marker, "unknown tool '#{tool_call.name}'", false) unless port

        context = context_for(chat, tool_call, run_at)
        return stamp(marker, "not authorized for tool '#{tool_call.name}'", false) unless port.allowed?(context)

        execute(marker, port, context, tool_call, config)
      end

      def execute(marker, port, context, tool_call, config)
        result = Timeout.timeout(config.policy.step_timeout) do
          port.call(context:, **tool_call.arguments.symbolize_keys)
        end
        case result
        in Success(payload) then stamp(marker, payload.is_a?(String) ? payload : payload.to_json, true)
        in Failure[_, message] then stamp(marker, message.to_s, false)
        end
      rescue Timeout::Error
        stamp(marker, "tool '#{tool_call.name}' timed out after #{config.policy.step_timeout}s", false)
      end

      def deny(marker, decision, config)
        tool_call = marker.parent_tool_call
        stamp(marker, denial_text(tool_call, decision, config), false)
      end

      def denial_text(tool_call, decision, config)
        if decision == EXPIRE
          ttl = ActiveSupport::Duration.build(config.policy.confirmation_ttl).inspect
          return "approval expired after #{ttl} — treat as denied and proceed accordingly"
        end

        base = "User denied: #{tool_call.name}(#{tool_call.arguments.to_json})"
        decision.to_s == "deny" ? base : "#{base} — #{decision}"
      end

      def context_for(chat, tool_call, run_at)
        Domain::Ports::ToolContext.new(
          chat:, user: chat.account, agent_name: chat.agent.to_s, depth: chat.depth,
          tool_call:, run_at:
        )
      end

      def stamp(marker, content, success)
        marker.update!(content:, tool_success: success)
        Success()
      end
    end
  end
end
```

Register in `container.rb`:

```ruby
register(:decision_applier) { Application::ApplyDecision.new }
```

and add to `container_spec.rb` alongside the existing key assertions:

```ruby
it "resolves decision_applier" do
  expect(ReAct::Container[:decision_applier]).to be_a(ReAct::Application::ApplyDecision)
end
```

- [ ] **Step 4: Run + rubocop + commit (with user go-ahead)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/apply_decision_spec.rb spec/domains/re_act/container_spec.rb`
Expected: PASS.

```bash
rtk git add app/domains/re_act/services spec/domains/re_act
rtk git commit -m "✨ ReAct 4b: ApplyDecision — approve executes frozen args, deny-by-default, answer stamps"
```

---

### Task 10: `RunAgent#route_decision` — the descent

**Files:**
- Modify: `app/domains/re_act/services/application/run_agent.rb`
- Modify: `spec/support/re_act_fakes.rb` (extend `FakeChat`)
- Test: `spec/domains/re_act/application/run_agent_spec.rb` (replace the NotImplementedError pin; add descent examples)

**Interfaces:**
- Consumes: `decision_applier` (Task 9, via `ReAct::Import`), `Chat#pending_tool_call` (Task 5), `AgentTool#call(context:, goal:, decision:)` shape (Task 6), `Tool#delegation?` (Task 1).
- Produces: `route_decision(chat, decision, config, run_at)` → `Success()` (proceed to advance) | `Success(RunOutcome::Suspended)` (tree parked again — `run` returns it without advancing) | `Failure[:invalid_decision, msg]`. `run` wraps: `routed = yield route_decision(...); return Success(routed) if routed.is_a?(Domain::RunOutcome::Suspended)`.

- [ ] **Step 1: Extend `FakeChat`**

In `spec/support/re_act_fakes.rb`, add to `FakeChat`:

```ruby
attr_accessor :account, :agent, :pending_tool_call
```

and extend `initialize`:

```ruby
def initialize(id: 1, depth: 0, goal: "test goal", status: "pending", root: nil,
               agent: "FakeAgent", account: :account, pending_tool_call: nil)
  @id     = id
  @depth  = depth
  @goal   = goal
  @status = status
  @root   = root
  @writes = []
  @tree   = [self]
  @agent  = agent
  @account = account
  @pending_tool_call = pending_tool_call
end
```

- [ ] **Step 2: Replace the pin and write failing descent specs**

In `run_agent_spec.rb`: delete the example asserting `NotImplementedError` for `decision:`. Add (top of file, next to the other lets — a fake applier and a fake delegation port):

```ruby
let(:applier_calls) { [] }
let(:decision_applier) do
  calls = applier_calls
  Class.new do
    include Dry::Monads[:result]
    define_method(:call) { |**kwargs| calls << [:call, kwargs]; Success() }
    define_method(:stamp_pending) { |chat, **kwargs| calls << [:stamp, kwargs]; Success() }
  end.new
end
```

add `decision_applier:` to the `run_agent` constructor helper, then:

```ruby
describe "route_decision (spec §7.3)" do
  def delegation_port(result)
    Class.new(ReAct::Domain::Ports::Tool) do
      include Dry::Monads[:result]
      define_method(:name) { "demo" }
      def description = "d"
      def schema = {}
      def delegation? = true
      define_method(:call) { |context:, goal:, decision: nil| result }
    end.new
  end

  def pending_call(name: "demo", goal: "frozen goal")
    Struct.new(:name, :arguments).new(name, {"goal" => goal})
  end

  it "applies the decision locally on an awaiting chat, then the loop continues" do
    chat.status = "awaiting_confirmation"
    result = run([-> { world.steps.push(final); Success() }], decision: "approve")

    expect(applier_calls.first.first).to eq(:call)
    expect(result).to be_success
    expect(chat.status).to eq("completed")
  end

  it "replays the frozen delegation on a blocked chat and stamps the child's answer" do
    chat.status = "blocked"
    chat.pending_tool_call = pending_call
    port = delegation_port(Success("child answer"))
    stub_config_tools([port])   # adapt: rebuild `config` with tools: [port]

    result = run([-> { world.steps.push(final); Success() }], decision: "approve")

    expect(applier_calls).to include([:stamp, {content: "child answer", success: true}])
    expect(result).to be_success
  end

  it "returns the Suspended outcome without advancing when the tree parks again" do
    suspended = ReAct::Domain::RunOutcome::Suspended.new(
      chat_id: chat.id, reason: :awaiting_input, pending_chat_id: 99
    )
    chat.status = "blocked"
    chat.pending_tool_call = pending_call
    stub_config_tools([delegation_port(Success(suspended))])

    result = run([], decision: "Berlin")   # no session turns — advance must not run

    expect(result).to eq(Success(suspended))
    expect(chat.writes).to be_empty
  end

  it "stamps a failure observation when the replayed child hard-fails" do
    chat.status = "blocked"
    chat.pending_tool_call = pending_call
    stub_config_tools([delegation_port(Failure[:tool_error, "sub-agent failed (max_depth): x"])])

    run([-> { world.steps.push(final); Success() }], decision: "approve")

    expect(applier_calls).to include(
      [:stamp, {content: "sub-agent failed (max_depth): x", success: false}]
    )
  end

  it "refuses a decision on a chat in any other status, with no writes" do
    chat.status = "running"
    result = run([], decision: "approve")

    expect(result.failure.first).to eq(:invalid_decision)
    expect(chat.writes).to be_empty
  end
end
```

(`stub_config_tools` = build the `config` let with `tools:` — restructure the spec's `config` let to accept tools, mirroring how `policy` is already parameterized.)

- [ ] **Step 3: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/run_agent_spec.rb`
Expected: FAIL — `NotImplementedError`.

- [ ] **Step 4: Implement**

In `run_agent.rb`, add `"decision_applier"` to the `ReAct::Import[...]` list. Replace the decision line in `run` and the `route_decision` stub:

```ruby
def run(chat, run_at, decision)
  config = registry.agent_config_for(chat)
  signal = signal_factory.call(root_chat_id: chat.root.id, run_at: run_at)

  yield ensure_open(chat)                 # closed chats never run — no writes
  yield signal.acquire                    # fence CAS: stale delivery exits silently
  yield check_depth(chat, config.policy)

  if decision
    routed = yield route_decision(chat, decision, config, run_at)
    return Success(routed) if routed.is_a?(Domain::RunOutcome::Suspended)
  end

  advance(chat, config, signal)
end
```

```ruby
# §7.3 descent, one level per recursion: apply locally at the pending chat;
# replay the frozen delegation when blocked (AgentTool#find_or_spawn lands
# on the existing child, and the decision threads down). Success(Suspended)
# = the tree parked again mid-descent; plain Success = proceed to advance.
def route_decision(chat, decision, config, run_at)
  case chat.status.to_s
  in "awaiting_confirmation" | "awaiting_input"
    decision_applier.call(chat:, decision:, config:, run_at:)
  in "blocked"
    descend(chat, decision, config, run_at)
  else
    Failure[:invalid_decision, "chat #{chat.id} is #{chat.status} — nothing to decide"]
  end
end

def descend(chat, decision, config, run_at)
  tool_call = chat.pending_tool_call
  port      = config.tools.find { |candidate| candidate.name == tool_call&.name }
  return Failure[:invalid_decision, "no pending delegation on chat #{chat.id}"] unless port&.delegation?

  case port.call(context: descent_context(chat, tool_call, run_at),
    goal: tool_call.arguments["goal"], decision:)
  in Success(Domain::RunOutcome::Suspended => outcome) then Success(outcome)
  in Success(payload) then decision_applier.stamp_pending(chat, content: payload.to_s, success: true)
  in Failure[_, message] then decision_applier.stamp_pending(chat, content: message.to_s, success: false)
  end
end

def descent_context(chat, tool_call, run_at)
  Domain::Ports::ToolContext.new(
    chat:, user: chat.account, agent_name: chat.agent.to_s, depth: chat.depth,
    tool_call:, run_at:
  )
end
```

- [ ] **Step 5: Run the whole application suite + rubocop + commit (with user go-ahead)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application`
Expected: PASS.

```bash
rtk git add app/domains/re_act/services/application spec/support/re_act_fakes.rb spec/domains/re_act/application
rtk git commit -m "✨ ReAct 4b: route_decision — recursive descent replays the frozen delegation"
```

---

### Task 11: `AskUserTool` + array support in schema/contract + `AskerAgent`

**Files:**
- Create: `app/domains/re_act/services/infrastructure/tools/ask_user_tool.rb`
- Modify: `app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb` (array `items` in `build_params_schema`)
- Modify: `app/domains/re_act/services/application/contracts/action_contract.rb` (`array: :array` in `TYPE_SPECS`)
- Modify: `spec/support/re_act_demo.rb` (add `AskerAgent`, register it)
- Test: `spec/domains/re_act/infrastructure/ask_user_tool_spec.rb`, extend `action_contract_spec.rb` and `ruby_llm_tool_adapter_spec.rb`

**Interfaces:**
- Produces: `AskUserTool` — name `"ask_user"`, never confirmable, not a delegation; `call(context:, question:, options: [])` → `Success(Suspended(reason: :awaiting_input, pending_chat_id: context.chat.id))`. The Task 3 propagate branch parks the chat.
- Produces: `ActionContract::TYPE_SPECS` gains `array: :array`; adapter emits `{"type" => "array", "items" => {"type" => "string"}}` for `:array` params.

- [ ] **Step 1: Failing specs**

`ask_user_tool_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Tools::AskUserTool do
  include Dry::Monads[:result]

  let(:root) { instance_double(ReAct::Chat, id: 1) }
  let(:chat) { instance_double(ReAct::Chat, id: 7, root:) }
  let(:context) do
    ReAct::Domain::Ports::ToolContext.new(chat:, user: :user, agent_name: "asker", depth: 0)
  end

  it_behaves_like "a ReAct tool port" do
    let(:tool) { described_class.new }
    let(:tool_context) { context }
  end

  it "is never confirmable and not a delegation" do
    expect(described_class.new.confirmable?).to be(false)
    expect(described_class.new.delegation?).to be(false)
  end

  it "returns an awaiting_input suspension pointing at the asking chat itself" do
    result = described_class.new.call(context:, question: "Which city?", options: %w[Paris Berlin])

    expect(result).to eq(
      Success(
        ReAct::Domain::RunOutcome::Suspended.new(
          chat_id: 1, reason: :awaiting_input, pending_chat_id: 7
        )
      )
    )
  end
end
```

In `action_contract_spec.rb`, add to the type table:

```ruby
it "validates array params" do
  contract = described_class.for({options: {type: :array}})
  expect(contract.call(options: %w[a b])).to be_success
  expect(contract.call(options: "not-an-array")).to be_failure
end
```

In `ruby_llm_tool_adapter_spec.rb`, add to the params-schema examples:

```ruby
it "emits items for array params" do
  port = stub_port(schema: {options: {type: :array, description: "labels"}})
  schema = build_adapter(port).params_schema
  expect(schema["properties"]["options"]).to eq(
    "type" => "array", "description" => "labels", "items" => {"type" => "string"}
  )
end
```

- [ ] **Step 2: Run to verify failures**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/ask_user_tool_spec.rb spec/domains/re_act/application/contracts/action_contract_spec.rb spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`

- [ ] **Step 3: Implement**

`ask_user_tool.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Tools
      # Elicitation (spec §9.3 mechanism, §7.4 cascade): the framework tool
      # behind awaiting_input. The Suspended outcome IS the payload — the
      # adapter's propagate branch parks the chat and leaves the Action
      # pending; the question/options live in the persisted ToolCall args,
      # where the envelope reads them.
      class AskUserTool < Domain::Ports::Tool
        include Dry::Monads[:result]

        SCHEMA = {
          question: {type: :string, description: "The single question to ask the user", required: true},
          options: {type: :array, description: "At most 4 short, mutually exclusive option labels"}
        }.freeze

        def name = "ask_user"

        def description
          "Ask the human user ONE question when a required detail is missing or the goal " \
            "is ambiguous. The run pauses until they answer."
        end

        def schema = SCHEMA

        # rubocop:disable Lint/UnusedMethodArgument -- question/options live in the persisted ToolCall args
        def call(context:, question:, options: [])
          Success(
            Domain::RunOutcome::Suspended.new(
              chat_id: context.chat.root.id,
              reason: :awaiting_input,
              pending_chat_id: context.chat.id
            )
          )
        end
        # rubocop:enable Lint/UnusedMethodArgument
      end
    end
  end
end
```

`action_contract.rb`:

```ruby
TYPE_SPECS = {string: :string, integer: :integer, number: :float, boolean: :bool, array: :array}.freeze
```

Adapter `build_params_schema` — extract per-property mapping:

```ruby
def build_params_schema
  properties = @port.schema.to_h { |param, spec| [param.to_s, property_for(spec)] }
  required   = @port.schema.select { |_, spec| spec[:required] }.keys.map(&:to_s)
  {
    "type" => "object",
    "properties" => properties,
    "required" => required,
    "additionalProperties" => false,
    "strict" => true
  }
end

def property_for(spec)
  type     = spec.fetch(:type, :string).to_s
  property = {"type" => type, "description" => spec[:description]}.compact
  property["items"] = {"type" => "string"} if type == "array"
  property
end
```

Add `AskerAgent` to `spec/support/re_act_demo.rb` (after `OrchestratorAgent`):

```ruby
# Pre-DSL asker (rewritten on the DSL in Phase 4c): may ask the user one
# question before looking a city up.
class AskerAgent
  def self.config
    @config ||= ReAct::Domain::AgentConfig.new(
      name: "asker",
      description: "Demo agent that may ask the user one clarifying question",
      model: "mistral-small-latest",
      role_prompt: "You are a city assistant. Ask the user when the target city is ambiguous, " \
                   "then look it up.",
      elicitation_prompt: "ELICITATION POLICY\nAsk at most ONE question, only when the target " \
                          "city is missing or ambiguous. Propose at most 4 options.",
      tools: [ReAct::Infrastructure::Tools::AskUserTool.new, LookupTool.new],
      policy: ReAct::Domain::Policy.new(max_steps: 6)
    )
  end
end
```

and register: `ReAct::Agents::Registry.register(:asker, AskerAgent)`.

- [ ] **Step 4: Run + rubocop + commit (with user go-ahead)**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS.

```bash
rtk git add app/domains/re_act spec/domains/re_act spec/support/re_act_demo.rb
rtk git commit -m "✨ ReAct 4b: AskUserTool — elicitation rides the propagate cascade"
```

---

### Task 12: Descent integration specs — approve, deny, answer, depth, fence (stage 4b gate)

**Files:**
- Modify: `spec/domains/re_act/integration/cascade_spec.rb` (extend)

**Interfaces:**
- Consumes: everything from Tasks 1–11 plus the Task 8 scripted rig. These are the spec's asserts 7–8 run offline.

- [ ] **Step 1: Add the descent examples**

Append to `cascade_spec.rb` (inside the existing describe, reusing `script_two_level_archive`, `fence`, `account`):

```ruby
it "approve descends via spawning_tool_call, executes frozen args once, and unwinds (assert 7)" do
  script_two_level_archive
  chat = ReAct.spawn(ReActDemo::OrchestratorAgent, goal: "Archive Berlin", account:)
  ReAct.run(chat:, run_at: 1.0)

  envelope = ReAct.run(chat:, run_at: 2.0, decision: "approve")

  child = chat.sub_chats.sole
  expect(ReActDemo::ArchiveTool.invocations).to eq([{city: "Berlin"}])
  expect(envelope[:status]).to eq(:completed)
  expect(envelope[:message]).to eq("Delegation complete: Berlin archived.")
  expect(child.reload.status).to eq("completed")
  expect(chat.reload.status).to eq("completed")
  # The delegation observation carries the child's final answer:
  expect(chat.messages.where(role: "tool").order(:id).last.content).to eq("Archived Berlin.")
end

it "deny at depth 2 makes the deepest chat replan and the tree still completes (assert 8)" do
  ReActScripted::Session.script("ReActDemo::OrchestratorAgent", [
    {tool: "demo", args: {"goal" => "Archive the city record for Berlin"}},
    {final: "Done, without archiving."}
  ])
  ReActScripted::Session.script("ReActDemo::DemoAgent", [
    {tool: "archive_city", args: {"city" => "Berlin"}},
    {final: "Understood — leaving Berlin unarchived."}
  ])
  chat = ReAct.spawn(ReActDemo::OrchestratorAgent, goal: "Archive Berlin", account:)
  ReAct.run(chat:, run_at: 1.0)

  envelope = ReAct.run(chat:, run_at: 2.0, decision: "no thanks")

  child = chat.sub_chats.sole
  expect(ReActDemo::ArchiveTool.invocations).to be_empty
  expect(envelope[:status]).to eq(:completed)
  denial = child.messages.where(role: "tool").order(:id).first.reload
  expect(denial.content).to include("User denied: archive_city")
  expect(denial.content).to include("— no thanks")
  expect(denial.tool_success).to be(false)
end

it "answers an ask_user question and the run continues (spec §7.4/§9.3)" do
  ReActScripted::Session.script("ReActDemo::AskerAgent", [
    {tool: "ask_user", args: {"question" => "Which city?", "options" => %w[Paris Berlin]}},
    {tool: "lookup", args: {"city" => "Berlin"}},
    {final: "Berlin's code is AQ-12."}
  ])
  chat = ReAct.spawn(ReActDemo::AskerAgent, goal: "Find the code for the city I mean", account:)

  parked = ReAct.run(chat:, run_at: 1.0)
  expect(parked[:status]).to eq(:awaiting_input)
  expect(parked[:question]).to eq("Which city?")
  expect(parked[:options].map { |option| option[:label] }).to eq(%w[Paris Berlin])
  expect(chat.reload.status).to eq("awaiting_input")

  envelope = ReAct.run(chat:, run_at: 2.0, decision: "Berlin")
  expect(envelope[:status]).to eq(:completed)
  answer = chat.messages.where(role: "tool").order(:id).first.reload
  expect(answer.content).to eq("Berlin")
  expect(answer.tool_success).to be(true)
end

it "a double-clicked resume loses the fence and writes nothing (spec §8.2)" do
  script_two_level_archive
  chat = ReAct.spawn(ReActDemo::OrchestratorAgent, goal: "Archive Berlin", account:)
  ReAct.run(chat:, run_at: 1.0)

  ReAct.run(chat:, run_at: 3.0, decision: "approve")
  stale = ReAct.run(chat:, run_at: 2.0, decision: "approve")

  expect(stale[:status]).to eq(:halted)
  expect(stale[:reason]).to eq(:superseded)
  expect(ReActDemo::ArchiveTool.invocations.size).to eq(1)
end

it "a depth-capped sub-agent hard-fails into a parent observation (spec depth guard)" do
  depth_capped = Class.new do
    def self.name = "ReActTemp::DepthCappedAgent"
    def self.config
      @config ||= ReAct::Domain::AgentConfig.new(
        name: "depth_capped", description: "always too deep", model: "mistral-small-latest",
        role_prompt: "r", elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
        policy: ReAct::Domain::Policy.new(max_depth: 0)
      )
    end
  end
  stub_const("ReActTemp::DepthCappedAgent", depth_capped)
  ReAct::Agents::Registry.register(:depth_capped, depth_capped)

  parent = Class.new do
    def self.name = "ReActTemp::DepthParent"
    def self.config
      @config ||= ReAct::Domain::AgentConfig.new(
        name: "depth_parent", description: "delegates too deep", model: "mistral-small-latest",
        role_prompt: "r", elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
        tools: [ReAct::Infrastructure::Tools::AgentTool.new(agent_ref: :depth_capped)],
        policy: ReAct::Domain::Policy.new(max_steps: 4)
      )
    end
  end
  stub_const("ReActTemp::DepthParent", parent)
  ReAct::Agents::Registry.register(:depth_parent, parent)

  ReActScripted::Session.script("ReActTemp::DepthParent", [
    {tool: "depth_capped", args: {"goal" => "anything"}},
    {final: "Could not delegate — reporting directly."}
  ])

  chat = ReAct.spawn(parent, goal: "delegate", account:)
  envelope = ReAct.run(chat:, run_at: 1.0)

  expect(envelope[:status]).to eq(:completed)
  observation = chat.messages.where(role: "tool").order(:id).first
  expect(observation.content).to include("sub-agent failed (max_depth)")
  expect(observation.tool_success).to be(false)
ensure
  ReAct::Agents::Registry.unregister(:depth_capped)
  ReAct::Agents::Registry.unregister(:depth_parent)
end
```

Note on the deny/answer observation lookups: `order(:id).first` targets the first tool message of that chat (the stamped marker). If a script produces more tool rows first, adjust the lookup to filter by content or `parent_tool_call`.

- [ ] **Step 2: Run and debug to green**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/cascade_spec.rb`
Expected: PASS. Debug systematically — these examples integrate every 4a/4b piece.

- [ ] **Step 3: Stage 4b gate**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS.

- [ ] **Step 4: Rubocop + commit (with user go-ahead)**

```bash
rtk git add spec/domains/re_act/integration
rtk git commit -m "✅ ReAct 4b gate: offline descent round trips — approve, deny-replan, answer, fence, depth"
```

---

## Stage 4c — Agents DSL, Registry lint, compose

### Task 13: `ReAct::Agents::Base` — the definitions DSL

**Files:**
- Create: `app/domains/re_act/services/agents/base.rb`
- Test: `spec/domains/re_act/agents/base_spec.rb`

**Interfaces:**
- Consumes: `Registry` (Task 4), `AgentTool` (Task 6), `Domain::AgentConfig`/`Policy`.
- Produces: class-level DSL — `agent_name(value)` (declaring it registers the class; getter with no args), `description/model/role/elicitation/output_schema` (same getter/setter shape), `tool(port)`, `sub_agent(name, description: nil, confirmable: false)`, `policy(**options)`; `.config` → memoized `AgentConfig`; `.sub_agent_refs` → array of referenced names (for `lint!`, Task 14). Agents subclass `Base` directly (no intermediate hierarchies — YAGNI).

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Agents::Base do
  include Dry::Monads[:result]

  def define_agent(name, &body)
    Class.new(described_class) do
      def self.name = "ReActTemp::#{object_id}"
    end.tap { |klass| klass.class_eval(&body) }
  end

  after do
    ReAct::Agents::Registry.unregister("dsl_test")
    ReAct::Agents::Registry.unregister("dsl_orchestrator")
  end

  it "builds an AgentConfig from the DSL and registers itself on agent_name" do
    klass = define_agent("dsl_test") do
      agent_name  "dsl_test"
      description "a DSL-defined test agent"
      model       "mistral-small-latest"
      role        "You are a test agent."
      elicitation ReAct::Elicitation::ZERO_BUDGET
      tool        ReActDemo::LookupTool.new
      policy      max_steps: 4
    end

    config = klass.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("dsl_test")
    expect(config.description).to eq("a DSL-defined test agent")
    expect(config.model).to eq("mistral-small-latest")
    expect(config.role_prompt).to eq("You are a test agent.")
    expect(config.elicitation_prompt).to eq(ReAct::Elicitation::ZERO_BUDGET)
    expect(config.tools.sole).to be_a(ReActDemo::LookupTool)
    expect(config.policy.max_steps).to eq(4)
    expect(ReAct::Agents::Registry.resolve("dsl_test")).to eq(klass)
  end

  it "materializes sub_agent refs as AgentTools with slot-3 overrides" do
    klass = define_agent("dsl_orchestrator") do
      agent_name  "dsl_orchestrator"
      description "orchestrates"
      model       "mistral-small-latest"
      role        "You orchestrate."
      elicitation ReAct::Elicitation::ZERO_BUDGET
      sub_agent   :demo, description: "Delegates ONE city lookup", confirmable: true
    end

    tool = klass.config.tools.sole
    expect(tool).to be_a(ReAct::Infrastructure::Tools::AgentTool)
    expect(tool.name).to eq("demo")
    expect(tool.description).to eq("Delegates ONE city lookup")
    expect(tool.confirmable?).to be(true)
    expect(klass.sub_agent_refs).to eq(%w[demo])
  end

  it "raises through AgentConfig when required DSL fields are missing" do
    klass = define_agent("dsl_test") do
      agent_name  "dsl_test"
      model       "mistral-small-latest"
      # description / role / elicitation missing
    end
    expect { klass.config }.to raise_error(Dry::Struct::Error)
  end
end
```

- [ ] **Step 2: Run to verify failure, then implement**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/base_spec.rb`

`base.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Agents
    # Definitions DSL (spec §4.5, design §5.1): one class per agent;
    # declaring agent_name IS registering it. .config produces the
    # AgentConfig the Phase 3 Resolver convention already consumes
    # (chats.agent → constantize → .config). Agents subclass Base directly.
    class Base
      class << self
        def agent_name(value = nil)
          return @agent_name if value.nil?

          @agent_name = value.to_s
          Registry.register(@agent_name, self)
        end

        def description(value = nil)   = dsl_attr(:description, value)
        def model(value = nil)         = dsl_attr(:model, value)
        def role(value = nil)          = dsl_attr(:role, value)
        def elicitation(value = nil)   = dsl_attr(:elicitation, value)
        def output_schema(value = nil) = dsl_attr(:output_schema, value)

        def tool(port) = tools << port

        # A lazy reference (spec §4.5): the AgentTool resolves the class at
        # call time, so definition/load order is irrelevant.
        def sub_agent(name, description: nil, confirmable: false)
          sub_agent_refs << name.to_s
          tools << Infrastructure::Tools::AgentTool.new(agent_ref: name, description:, confirmable:)
        end

        def policy(**options)
          return @policy_options || {} if options.empty?

          @policy_options = options
        end

        def tools = @tools ||= []

        def sub_agent_refs = @sub_agent_refs ||= []

        def config
          @config ||= Domain::AgentConfig.new(
            name: agent_name,
            description: @description,
            model: @model,
            role_prompt: @role,
            elicitation_prompt: @elicitation,
            tools: tools,
            policy: Domain::Policy.new(**policy),
            output_schema: @output_schema
          )
        end

        private

        def dsl_attr(key, value)
          return instance_variable_get(:"@#{key}") if value.nil?

          instance_variable_set(:"@#{key}", value)
        end
      end
    end
  end
end
```

Expected: PASS.

Note: `output_schema` is DSL passthrough only — the `with_schema` runtime wiring is Phase 5 (design §5.1).

- [ ] **Step 3: Rubocop + commit (with user go-ahead)**

```bash
rtk git add app/domains/re_act/services/agents spec/domains/re_act/agents
rtk git commit -m "✨ ReAct 4c: agent definitions DSL — declaring agent_name registers the class"
```

---

### Task 14: `Registry.lint!`

**Files:**
- Modify: `app/domains/re_act/services/agents/registry.rb`
- Test: `spec/domains/re_act/agents/registry_spec.rb` (extend)

**Interfaces:**
- Produces: `Registry.lint!` — (a) forces `.config` on every registered definition (raises on invalid — which enforces the elicitation prompt), (b) raises `ArgumentError` when any registered tool's schema declares the reserved `context` param (Phase 3 final-review handoff, user-approved addition), (c) returns the first `sub_agent` reference cycle as an array of names (`[]` when none) and logs a warning for cycles and for refs to unregistered names. Boot/CI usage is the host's choice; the ReAct suite calls it in a spec.

- [ ] **Step 1: Failing spec**

```ruby
describe ".lint!" do
  after do
    described_class.unregister("cyclic_a")
    described_class.unregister("cyclic_b")
  end

  def dsl_agent(name, sub: nil)
    Class.new(ReAct::Agents::Base) do
      def self.name = "ReActTemp::Lint#{object_id}"
    end.tap do |klass|
      klass.agent_name(name)
      klass.description("d")
      klass.model("m")
      klass.role("r")
      klass.elicitation(ReAct::Elicitation::ZERO_BUDGET)
      klass.sub_agent(sub) if sub
    end
  end

  it "returns [] when the definition graph is acyclic and all configs construct" do
    expect(described_class.lint!).to eq([])
  end

  it "returns the cycle path when sub_agent references form a loop" do
    dsl_agent("cyclic_a", sub: :cyclic_b)
    dsl_agent("cyclic_b", sub: :cyclic_a)
    expect(described_class.lint!).to eq(%w[cyclic_a cyclic_b cyclic_a])
  end

  it "raises when a registered definition's config cannot construct" do
    broken = Class.new(ReAct::Agents::Base) { def self.name = "ReActTemp::Broken" }
    broken.agent_name("cyclic_a")   # registered but description/role/etc. missing
    expect { described_class.lint! }.to raise_error(Dry::Struct::Error)
  end

  it "raises when a registered tool schema declares the reserved 'context' param" do
    bad_tool = Class.new(ReAct::Domain::Ports::Tool) do
      def name = "bad"
      def description = "d"
      def schema = {context: {type: :string}}
      def call(context:, **) = nil
    end
    agent = dsl_agent("cyclic_a")
    agent.tool(bad_tool.new)
    agent.instance_variable_set(:@config, nil)   # drop the memo so config rebuilds with the tool

    expect { described_class.lint! }
      .to raise_error(ArgumentError, /reserved param 'context'/)
  end
end
```

- [ ] **Step 2: Run to verify failure, implement, re-run**

Add to `registry.rb` (public class methods):

```ruby
# Boot/CI check (spec §4.5, §11.4): every registered config must construct
# (this enforces the elicitation prompt), no tool schema may claim the
# reserved 'context' param, and definition-graph cycles are warned about —
# Policy#max_depth remains the runtime enforcement.
def lint!
  catalog.each_value(&:config)
  ensure_no_reserved_params!
  cycle = detect_cycle
  Rails.logger.warn("[ReAct::Agents::Registry] sub_agent cycle: #{cycle.join(" → ")}") if cycle.any?
  cycle
end
```

and private:

```ruby
# "context" is the adapter-injected keyword (spec §4.7) — a schema claiming
# it would collide at call time.
def ensure_no_reserved_params!
  catalog.each do |name, klass|
    klass.config.tools.each do |tool|
      next unless tool.schema.keys.map(&:to_s).include?("context")

      raise ArgumentError,
        "agent '#{name}' tool '#{tool.name}' declares reserved param 'context'"
    end
  end
end
```

```ruby
def detect_cycle
  catalog.each_key do |name|
    path = find_cycle(name, [])
    return path if path
  end
  []
end

def find_cycle(name, path)
  return path + [name] if path.include?(name)

  klass = catalog[name]
  return nil unless klass.respond_to?(:sub_agent_refs)

  klass.sub_agent_refs.each do |ref|
    unless catalog.key?(ref)
      Rails.logger.warn("[ReAct::Agents::Registry] '#{name}' references unregistered agent '#{ref}'")
      next
    end
    found = find_cycle(ref, path + [name])
    return found if found
  end
  nil
end
```

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/registry_spec.rb`
Expected: PASS.

- [ ] **Step 3: Rubocop + commit (with user go-ahead)**

```bash
rtk git add app/domains/re_act/services/agents spec/domains/re_act/agents
rtk git commit -m "✨ ReAct 4c: Registry.lint! — config construction + sub_agent cycle warning"
```

---

### Task 15: `ReAct.compose` — registration-backed ad-hoc composition

**Files:**
- Modify: `app/domains/re_act/re_act.rb`
- Test: `spec/domains/re_act/facade_spec.rb` (extend)

**Interfaces:**
- Produces: `ReAct.compose(name:, model:, role:, elicitation:, description: nil, tools: [], agents: [], policy: {})` → a registered `Class` under `ReAct::Composed::<CamelizedName>` (so `chats.agent` constantizes on resume — user decision #3, superseding spec §4.5's ephemeral compose). Duplicate registry name or constant raises `Registry::DuplicateName`. Also produces the `ReAct::Composed` namespace module.

- [ ] **Step 1: Failing spec**

Add to `facade_spec.rb`:

```ruby
describe ".compose (design §5.3)" do
  after do
    ReAct::Agents::Registry.unregister("quick_triage")
    ReAct::Composed.send(:remove_const, :QuickTriage) if ReAct::Composed.const_defined?(:QuickTriage, false)
  end

  def compose_triage
    ReAct.compose(
      name: "quick_triage",
      model: "mistral-small-latest",
      role: "Run a fast city check and summarize.",
      elicitation: ReAct::Elicitation::ZERO_BUDGET,
      agents: %i[demo],
      policy: {max_steps: 4}
    )
  end

  it "defines, names, and registers a real class — resume-safe by construction" do
    klass = compose_triage

    expect(klass.name).to eq("ReAct::Composed::QuickTriage")
    expect(ReAct::Agents::Registry.resolve("quick_triage")).to eq(klass)
    expect(klass.config.tools.sole).to be_a(ReAct::Infrastructure::Tools::AgentTool)
    expect(klass.config.policy.max_steps).to eq(4)
    # The persistence convention holds: constantize round-trips.
    expect(klass.name.constantize.config.name).to eq("quick_triage")
  end

  it "spawns chats whose agent column recovers the composed config" do
    klass = compose_triage
    chat  = ReAct.spawn(klass, goal: "check Berlin", account:)
    expect(chat.agent).to eq("ReAct::Composed::QuickTriage")
    expect(ReAct::Agents::Resolver.new.agent_config_for(chat)).to eq(klass.config)
  end

  it "raises on a duplicate name" do
    compose_triage
    expect { compose_triage }.to raise_error(ReAct::Agents::Registry::DuplicateName)
  end
end
```

- [ ] **Step 2: Run to verify failure, implement, re-run**

In `re_act.rb`, add the namespace and the method:

```ruby
module ReAct
  # Composed agents get real constants here so chats.agent can constantize
  # on resume (design §5.3 — supersedes spec §4.5's ephemeral compose).
  module Composed; end

  class << self
    # ... existing run/spawn ...

    def compose(name:, model:, role:, elicitation:, description: nil,
                tools: [], agents: [], policy: {})
      const_name = name.to_s.underscore.camelize
      ensure_composable!(name, const_name)

      klass = Class.new(Agents::Base)
      Composed.const_set(const_name, klass)   # named BEFORE registration — chats.agent needs the constant path
      klass.description(description || "Composed agent '#{name}'")
      klass.model(model)
      klass.role(role)
      klass.elicitation(elicitation)
      tools.each { |port| klass.tool(port) }
      agents.each { |ref| klass.sub_agent(ref) }
      klass.policy(**policy)
      klass.agent_name(name)
      klass
    end

    private

    def ensure_composable!(name, const_name)
      if Agents::Registry.names.include?(name.to_s)
        raise Agents::Registry::DuplicateName, "agent '#{name}' is already registered"
      end
      return unless Composed.const_defined?(const_name, false)

      raise Agents::Registry::DuplicateName, "ReAct::Composed::#{const_name} is already defined"
    end
  end
end
```

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/facade_spec.rb`
Expected: PASS.

- [ ] **Step 3: Rubocop + commit (with user go-ahead)**

```bash
rtk git add app/domains/re_act/re_act.rb spec/domains/re_act/facade_spec.rb
rtk git commit -m "✨ ReAct 4c: ReAct.compose — registration-backed, resume-safe composition"
```

---

### Task 16: Demo agents on the DSL (stage 4c gate)

**Files:**
- Modify: `spec/support/re_act_demo.rb`

**Interfaces:**
- Produces: `ReActDemo::DemoAgent`, `OrchestratorAgent`, `AskerAgent` as `ReAct::Agents::Base` subclasses with **identical config values** (name, description, model, role, elicitation, tools, policy) — the Phase 3 VCR cassettes must keep replaying byte-for-byte (the system prompt derives from role/tools/elicitation, all unchanged). The explicit `Registry.register` lines are deleted — `agent_name` registers.

- [ ] **Step 1: Rewrite the three agents**

Replace the three hand-written classes and the `Registry.register` lines with:

```ruby
class DemoAgent < ReAct::Agents::Base
  agent_name  "demo"
  description "Demo agent for ReAct Phase 3 integration tests"
  model       "mistral-small-latest"
  role        "You are a city-records assistant. Use your tools to look up or archive city records."
  elicitation ReAct::Elicitation::ZERO_BUDGET
  tool        LookupTool.new
  tool        ArchiveTool.new
  policy      max_steps: 6
end

class OrchestratorAgent < ReAct::Agents::Base
  agent_name  "demo_orchestrator"
  description "Coordinates city work by delegating to the demo city-records agent"
  model       "mistral-small-latest"
  role        "You are an orchestrator. Delegate city-record work to your demo tool " \
              "with a complete goal, then report the result."
  elicitation ReAct::Elicitation::ZERO_BUDGET
  sub_agent   :demo
  policy      max_steps: 6
end

class AskerAgent < ReAct::Agents::Base
  agent_name  "asker"
  description "Demo agent that may ask the user one clarifying question"
  model       "mistral-small-latest"
  role        "You are a city assistant. Ask the user when the target city is ambiguous, " \
              "then look it up."
  elicitation "ELICITATION POLICY\nAsk at most ONE question, only when the target city is " \
              "missing or ambiguous. Propose at most 4 options."
  tool        ReAct::Infrastructure::Tools::AskUserTool.new
  tool        LookupTool.new
  policy      max_steps: 6
end
```

Keep the exact string values from the current file — the code above must match what Tasks 8/11 wrote (`role`, `description`, `elicitation` verbatim), which in turn match Phase 3.

- [ ] **Step 2: Stage 4c gate — the whole ReAct suite, cassettes replaying offline**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act`
Expected: PASS with zero live HTTP — in particular `spec/domains/re_act/integration/phase3_smoke_spec.rb` must replay its cassettes unchanged (identical system prompts). If VCR reports a request mismatch, diff the generated system prompt against the cassette body and fix the DSL values, not the cassette.

- [ ] **Step 3: Rubocop + commit (with user go-ahead)**

```bash
rtk git add spec/support/re_act_demo.rb
rtk git commit -m "✅ ReAct 4c gate: demo agents on the definitions DSL, Phase 3 cassettes unchanged"
```

---

## Stage 4d — Lifecycle guards & live smoke

### Task 17: Fence-key cleanup on terminal envelopes

**Files:**
- Modify: `app/domains/re_act/jobs/agent_run_job.rb`
- Test: `spec/domains/re_act/jobs/agent_run_job_spec.rb` (extend)

**Interfaces:**
- Consumes: `RedisFenceSignal.clear!(root_chat_id, tenant:)` (already exists).
- Produces: after `ReAct.run`, the job clears the fence + signal keys when `envelope[:status]` is terminal (`:completed`/`:failed`/`:halted`/`:closed`) — **except** when `envelope[:reason] == :superseded`: the loser must not clear the fence the successor owns (spec §8.2 rule 3).

- [ ] **Step 1: Failing specs**

Add to `agent_run_job_spec.rb` (reuse its existing account/chat setup and `ReAct.run` stubbing idiom):

```ruby
it "clears the fence keys on a terminal envelope" do
  allow(ReAct).to receive(:run).and_return({status: :completed, message: "", options: [], chat_id: chat.id})
  allow(ReAct::Infrastructure::Signals::RedisFenceSignal).to receive(:clear!)

  described_class.perform_now(account.id, chat_id: chat.id, run_at: 1.0)

  expect(ReAct::Infrastructure::Signals::RedisFenceSignal).to have_received(:clear!).with(chat.id)
end

it "does not clear when parked (resumable)" do
  allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "", options: [], chat_id: chat.id})
  allow(ReAct::Infrastructure::Signals::RedisFenceSignal).to receive(:clear!)

  described_class.perform_now(account.id, chat_id: chat.id, run_at: 1.0)

  expect(ReAct::Infrastructure::Signals::RedisFenceSignal).not_to have_received(:clear!)
end

it "does not clear when superseded — the successor owns the fence" do
  allow(ReAct).to receive(:run).and_return({status: :halted, reason: :superseded, message: "", options: [], chat_id: chat.id})
  allow(ReAct::Infrastructure::Signals::RedisFenceSignal).to receive(:clear!)

  described_class.perform_now(account.id, chat_id: chat.id, run_at: 1.0)

  expect(ReAct::Infrastructure::Signals::RedisFenceSignal).not_to have_received(:clear!)
end
```

- [ ] **Step 2: Run to verify failure, implement, re-run**

In `agent_run_job.rb`:

```ruby
TERMINAL_STATUSES = %i[completed failed halted closed].freeze
```

inside `perform`'s `organization.switch` block, after `ReAct.run`:

```ruby
envelope = ReAct.run(chat:, run_at:, decision:)
clear_fence(chat, envelope)
Rails.logger.info("[ReAct::AgentRunJob] chat=#{chat.id} status=#{envelope[:status]}")
```

private:

```ruby
# The superseded loser writes nothing it no longer owns — including the
# fence key the successor is running under (spec §8.2 rule 3).
def clear_fence(chat, envelope)
  return unless TERMINAL_STATUSES.include?(envelope[:status])
  return if envelope[:reason] == :superseded

  Infrastructure::Signals::RedisFenceSignal.clear!(chat.root.id)
end
```

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/jobs/agent_run_job_spec.rb`
Expected: PASS.

- [ ] **Step 3: Rubocop + commit (with user go-ahead)**

```bash
rtk git add app/domains/re_act/jobs spec/domains/re_act/jobs
rtk git commit -m "✨ ReAct 4d: fence-key cleanup on terminal envelopes"
```

---

### Task 18: `ConfirmationTtlSweeperJob` + cron entry

**Files:**
- Create: `app/domains/re_act/jobs/confirmation_ttl_sweeper_job.rb`
- Modify: `config/initializers/good_job.rb` (add cron entry)
- Test: `spec/domains/re_act/jobs/confirmation_ttl_sweeper_job_spec.rb`

**Interfaces:**
- Consumes: `ApplyDecision::EXPIRE` (Task 9), `Container[:registry]`, `AgentRunJob` args shape.
- Produces: an hourly cron job that iterates tenants (`Organization.find_each` + `organization.switch`, the `Commerce::DailyGuaranteeSweepJob` idiom), finds `awaiting_confirmation`/`awaiting_input` chats older than their policy's `confirmation_ttl`, and enqueues a normal resume with the expiry decision — the tree unwinds through the ordinary deny path (spec §8.4). Per-org failures are logged, not raised.

- [ ] **Step 1: Failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::ConfirmationTtlSweeperJob do
  let(:account) { create(:account) }

  def parked_chat(age:)
    ReAct::Chat.create!(account:, agent: "ReActDemo::DemoAgent", goal: "g",
      depth: 0, status: :awaiting_confirmation)
      .tap { |chat| chat.update_column(:updated_at, age.ago) }
  end

  it "enqueues an expiry resume for chats parked past their confirmation_ttl" do
    stale = parked_chat(age: 2.days)

    expect { described_class.perform_now }.to have_enqueued_job(ReAct::AgentRunJob)
      .with(account.id, hash_including(chat_id: stale.id,
        decision: ReAct::Application::ApplyDecision::EXPIRE))
  end

  it "leaves freshly parked chats alone" do
    parked_chat(age: 1.hour)

    expect { described_class.perform_now }.not_to have_enqueued_job(ReAct::AgentRunJob)
  end
end
```

(DemoAgent's policy uses the default `confirmation_ttl: 86_400` — 2 days is stale, 1 hour is fresh. If `have_enqueued_job` needs the GoodJob test adapter, tag the examples with the suite's existing `queue_adapter: :good_job` metadata convention.)

- [ ] **Step 2: Run to verify failure, implement, re-run**

`confirmation_ttl_sweeper_job.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # A parked tree must not rot (spec §8.4): chats awaiting a human past
  # their policy's confirmation_ttl get a deny-by-timeout — enqueued as a
  # NORMAL resume with the expiry decision, so the tree unwinds through the
  # ordinary deny path and the observation text notes the expiry.
  class ConfirmationTtlSweeperJob < ApplicationJob
    queue_as :cron

    PARKED = %i[awaiting_confirmation awaiting_input].freeze

    def perform
      Organization.find_each do |organization|
        organization.switch { sweep }
      rescue => e
        Rails.logger.error("[ReAct::ConfirmationTtlSweeper] org=#{organization.id} #{e.class}: #{e.message}")
      end
    end

    private

    def sweep
      Chat.where(status: PARKED).find_each do |chat|
        ttl = Container[:registry].agent_config_for(chat).policy.confirmation_ttl
        next if chat.updated_at > ttl.seconds.ago

        AgentRunJob.perform_later(
          chat.root.account_id,
          chat_id: chat.root.id,
          run_at: Time.current.to_f,
          decision: Application::ApplyDecision::EXPIRE
        )
      end
    end
  end
end
```

Cron entry in `config/initializers/good_job.rb` (inside `config.good_job.cron`):

```ruby
re_act_confirmation_ttl_sweep: {
  class: "ReAct::ConfirmationTtlSweeperJob",
  cron: "0 * * * *",
  queue: "cron"
}
```

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/jobs/confirmation_ttl_sweeper_job_spec.rb`
Expected: PASS.

- [ ] **Step 3: Rubocop + commit (with user go-ahead)**

```bash
rtk git add app/domains/re_act/jobs config/initializers/good_job.rb spec/domains/re_act/jobs
rtk git commit -m "✨ ReAct 4d: confirmation TTL sweeper — deny-by-timeout through the normal resume path"
```

---

### Task 19: Live VCR smoke — spec asserts 7–8 (phase exit gate)

**Files:**
- Create: `spec/domains/re_act/integration/phase4_smoke_spec.rb`
- Create (recorded): cassettes under `spec/cassettes/`

**Interfaces:**
- Consumes: everything. Mirrors `phase3_smoke_spec.rb`'s tagging/cassette/VCR conventions — **read that file first and copy its setup verbatim** (`:mistral` tag, cassette naming, `RERECORD_CASSETTES` handling).

- [ ] **Step 1: Write the smoke spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

# Live two-level delegation (spec §12 asserts 7–8) against
# mistral-small-latest; recorded once, replayed offline. Re-record with:
#   RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/phase4_smoke_spec.rb
# If the small model won't delegate reliably, tighten the goal wording
# first; fall back to mistral-large-latest in the demo agents only as a
# last resort (then re-record Phase 3's cassettes too).
RSpec.describe "ReAct Phase 4 smoke", :mistral, type: :model do
  let(:account) { create(:account) }

  before { ReActDemo::ArchiveTool.reset! }

  it "cascades, approves with frozen args, and unwinds (assert 7)" do
    chat = ReAct.spawn(
      ReActDemo::OrchestratorAgent,
      goal: "Use your demo tool to archive the city record for Berlin.",
      account:
    )

    parked = ReAct.run(chat:, run_at: Time.current.to_f)

    child = chat.sub_chats.sole
    expect(parked[:status]).to eq(:awaiting_confirmation)
    expect(parked[:chain]).to eq(%w[demo_orchestrator demo])
    expect(parked[:pending_tool]).to eq("archive_city")
    expect(chat.reload.status).to eq("blocked")
    expect(child.status).to eq("awaiting_confirmation")
    expect(ReActDemo::ArchiveTool.invocations).to be_empty

    envelope = ReAct.run(chat:, run_at: Time.current.to_f, decision: "approve")

    expect(ReActDemo::ArchiveTool.invocations.size).to eq(1)
    expect(envelope[:status]).to eq(:completed)
    expect(chat.reload.status).to eq("completed")
    expect(child.reload.status).to eq("completed")
  end

  it "denies at depth 2 — the deepest chat replans and the tree completes (assert 8)" do
    chat = ReAct.spawn(
      ReActDemo::OrchestratorAgent,
      goal: "Use your demo tool to archive the city record for Paris.",
      account:
    )
    ReAct.run(chat:, run_at: Time.current.to_f)

    envelope = ReAct.run(chat:, run_at: Time.current.to_f, decision: "deny")

    expect(ReActDemo::ArchiveTool.invocations).to be_empty
    expect(envelope[:status]).to eq(:completed)
    child = chat.sub_chats.sole
    expect(child.reload.status).to eq("completed")
    expect(child.messages.where(role: "tool").where.not(tool_success: nil)
      .order(:id).first.content).to include("User denied")
  end
end
```

Copy the VCR/cassette boilerplate from `phase3_smoke_spec.rb` exactly (tag config, cassette options, any fence-key housekeeping it documents).

- [ ] **Step 2: Record the cassettes (needs `MISTRAL_API_KEY`)**

Run: `RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/phase4_smoke_spec.rb`
Expected: 2 examples, 0 failures; new cassette YAML under `spec/cassettes/`.

- [ ] **Step 3: Replay offline**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/phase4_smoke_spec.rb`
Expected: PASS with zero live HTTP.

- [ ] **Step 4: Phase 4 exit gate**

Run: `rtk proxy with-rvm bin/rake`
Expected: green across spec, erb_lint, eslint, stylelint, rubocop.

- [ ] **Step 5: Refresh the knowledge graph**

Run: `graphify update .`

- [ ] **Step 6: Commit (with user go-ahead)**

```bash
rtk git add spec/domains/re_act/integration spec/cassettes
rtk git commit -m "✅ ReAct Phase 4 exit: live cascade/descent smoke green (spec asserts 7–8)"
```

---

## Self-Review Notes

- **Design coverage:** design §3.1→Tasks 1–2; §3.3→Task 3; Registry (§5.2 core)→Task 4; §3.2→Tasks 5–6; §3.4→Task 7; §3.5 gate→Task 8; §4.2→Task 9; §4.1→Task 10; §4.3→Task 11; §4.5 gate→Task 12; §5.1→Task 13; §5.2 lint→Task 14; §5.3→Task 15; §5.4 gate→Task 16; §6.2→Task 17; §6.1→Task 18; §6.3–6.4→Task 19. Deferred table (§7) intentionally has no tasks.
- **Type consistency spot-checks:** `AgentTool#call(context:, goal:, decision: nil)` is invoked with exactly that shape by the adapter path (via `**args` + no decision) and by `RunAgent#descend` (Task 10); `ApplyDecision#call(chat:, decision:, config:, run_at:)` matches `route_decision`'s call site and the sweeper passes `ApplyDecision::EXPIRE` as `decision:`; `current_tool_call_id` is a zero-arg callable in Tasks 2, 8 (ScriptedSession) and the adapter default; `pending` hash keys (`:chain`, `:pending_tool`, `:pending_args`) match between facade (Task 7) and builder specs.
- **Known verify-at-implementation points:** `RubyLLM::Tool::Halt#content` reader (Task 8 note); `on_tool_call` chaining on the acts_as_chat model (proved by the Phase 0 spike, re-verified by Task 19's live recording); `have_enqueued_job` adapter metadata (Task 18 note); adapter/session spec helper names (Tasks 2–3 say "adapt to the file's style" for helper *names* only — the assertions themselves are specified).
- **Existing-spec impact:** Task 10 is the only task that removes an existing example (the `route_decision` NotImplementedError pin, explicitly a Phase 2 placeholder contract). Phase 3 cassettes are protected by the Task 16 gate.
