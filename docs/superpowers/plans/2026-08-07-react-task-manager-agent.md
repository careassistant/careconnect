# ReAct Task Manager Agent Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a standalone `ReAct::TaskManagerAgent` + `ReAct::TaskManagerJob` that lets an LLM narrate and juggle multiple staff requests in flight, by spawning/resuming independent `AssistantAgent` task-chats through three new tools — with zero changes to the ReAct engine, `AssistantAgent`, `ChatJob`, or `TaskScheduler`.

**Architecture:** Three `Domain::Ports::Tool` subclasses (`start_task`, `resume_task`, `list_tasks`) call `ReAct.spawn`/`ReAct.run` directly against independent `AssistantAgent` root chats — never `sub_agent`/`AgentTool` — and track them via the existing `ReAct::Task` model, reusing `TaskScheduler#record_outcome` for status mapping and the ported `ResponseGate` for a deterministic "does this reply answer that parked task" hint. A new `TaskManagerAgent` (one persistent root chat per account, no confirmable/elicitation tools of its own) wires the three tools together with a role prompt. A new `TaskManagerJob` is the thin, unwired (no `ChatChannel` connection) entry point.

**Tech Stack:** Rails, `ruby_llm`/`RubyLLM::Tool` via the existing `ReAct::Domain::Ports::Tool` port, `dry-monads`, RSpec + FactoryBot (per `rspec-patterns`), `ros-apartment` multi-tenancy.

## Global Constraints

- Zero changes to the ReAct engine (`RunAgent`, `AgentTool`, `RubyLLMToolAdapter`, `Chat`, fence/cascade code).
- Zero changes to `app/domains/re_act/agents/assistant_agent.rb`, `app/domains/re_act/jobs/chat_job.rb`, or `app/domains/re_act/services/task_scheduler.rb`.
- No new migration — reuse `ReAct::Task` (`app/domains/re_act/models/task.rb`) exactly as it exists today.
- No `Assistant::ChatChannel` wiring — this job is not reachable from the frontend in this plan.
- Every tool follows the `Domain::Ports::Tool` contract: `Success(String)` → observation, `Failure[:tool_error, msg]` → error observation (`app/domains/re_act/services/domain/ports/tool.rb`).
- Run `with-rvm bin/rubocop <changed files>` at the end of each task and fix any offenses before committing (per project `CLAUDE.md`).
- Full spec source: `docs/superpowers/specs/2026-08-07-react-task-manager-agent-design.md`.

---

### Task 1: `ReAct::Tools::StartTask`

**Files:**
- Create: `app/domains/re_act/agents/tools/start_task.rb`
- Test: `spec/domains/re_act/agents/tools/start_task_spec.rb`

**Interfaces:**
- Consumes: `ReAct.spawn(agent_class, goal:, account:)`, `ReAct.run(chat:, run_at:, message:)` (existing facade, `app/domains/re_act/re_act.rb`); `ReAct::TaskScheduler#record_outcome(task:, envelope:)` (existing, `app/domains/re_act/services/task_scheduler.rb`); `ReAct::Task.create!` (existing model).
- Produces: `ReAct::Tools::StartTask.new` — a `Domain::Ports::Tool` with `name == "start_task"`, `schema == {request: {type: :string, description: "The staff request, verbatim", required: true}}`, `#call(context:, request:)` → `Success("task #<id>: <status> — <message or options>")` or raises nothing (no failure path — `ReAct.spawn`/`ReAct.run` don't raise under normal conditions).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/start_task_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::StartTask do
  include Dry::Monads[:result]

  let(:account) { create(:account) }
  let(:calling_chat) { ReAct::Chat.create!(agent: "task_manager", goal: "t", account:, depth: 0, status: :pending) }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(
      chat: calling_chat, user: account, agent_name: "task_manager", depth: 0, run_at: Time.zone.now
    )
  end
  let(:tool) { described_class.new }

  it_behaves_like "a ReAct tool port"

  describe "#call" do
    before { allow(ReAct).to receive(:run).and_return({status: :completed, message: "Carl is queued."}) }

    it "spawns a fresh AssistantAgent root chat and runs the request as its first turn" do
      tool.call(context: tool_context, request: "queue Carl for a haircut")

      spawned = ReAct::Chat.find_by(agent: "ReAct::AssistantAgent")
      expect(spawned).to be_present
      expect(spawned.account).to eq(account)
      expect(ReAct).to have_received(:run)
        .with(chat: spawned, run_at: tool_context.run_at, message: "queue Carl for a haircut")
    end

    it "creates a Task row mirroring the run's outcome" do
      expect { tool.call(context: tool_context, request: "queue Carl for a haircut") }
        .to change(ReAct::Task, :count).by(1)

      task = ReAct::Task.for_account(account).sole
      expect(task).to be_done
      expect(task.label).to eq("queue Carl for a haircut")
    end

    it "returns a success observation naming the task and its outcome" do
      result = tool.call(context: tool_context, request: "queue Carl for a haircut")
      task   = ReAct::Task.for_account(account).sole
      expect(result).to eq(Success("task ##{task.id}: completed — Carl is queued."))
    end

    context "when the spawned task parks on a confirmation" do
      before do
        allow(ReAct).to receive(:run)
          .and_return({status: :awaiting_confirmation, message: "Alice is busy — start with Dana instead?"})
      end

      it "tracks the task as parked with the confirmation prompt as its label" do
        tool.call(context: tool_context, request: "start Neil's session")

        task = ReAct::Task.for_account(account).sole
        expect(task).to be_parked
        expect(task.label).to eq("Alice is busy — start with Dana instead?")
      end
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/start_task_spec.rb`
Expected: FAIL with `NameError: uninitialized constant ReAct::Tools::StartTask`

- [ ] **Step 3: Write the implementation**

```ruby
# app/domains/re_act/agents/tools/start_task.rb
# frozen_string_literal: true

module ReAct
  module Tools
    # Starts a brand-new AssistantAgent task-chat for a staff request. Calls
    # ReAct.spawn/ReAct.run directly — never sub_agent/AgentTool — so the
    # spawned chat is a genuine independent root, exactly like
    # ReAct::TaskScheduler's own task-chats (design
    # 2026-08-07-react-task-manager-agent-design.md §2-4). Tracked via the
    # existing ReAct::Task model; status mapping is delegated to
    # TaskScheduler#record_outcome rather than reimplemented.
    class StartTask < Domain::Ports::Tool
      include Dry::Monads[:result]

      GOAL = "Open-ended staff assistant conversation"

      def name = "start_task"

      def description
        "Starts a brand-new task for a staff request that is NOT answering a " \
          "pending one (call list_tasks first if unsure). Runs it immediately and " \
          "reports whether it finished or is waiting on a confirmation or a question."
      end

      def schema
        {request: {type: :string, description: "The staff request, verbatim", required: true}}
      end

      def call(context:, request:)
        account  = context.chat.account
        chat     = ReAct.spawn(AssistantAgent, goal: GOAL, account:)
        envelope = ReAct.run(chat:, run_at: context.run_at, message: request)
        task     = Task.create!(
          account_id: account.id,
          root_chat: chat,
          status: :active,
          label: request.to_s.strip.truncate(80).presence || "New task"
        )
        TaskScheduler.new(account:).record_outcome(task:, envelope:)
        Success("task ##{task.id}: #{summary(envelope)}")
      end

      private

      def summary(envelope)
        "#{envelope[:status]} — #{envelope[:message] || envelope[:options]}"
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/start_task_spec.rb`
Expected: PASS (10 examples: 6 from the shared "a ReAct tool port" group, 4 explicit)

- [ ] **Step 5: Rubocop**

Run: `with-rvm bin/rubocop app/domains/re_act/agents/tools/start_task.rb spec/domains/re_act/agents/tools/start_task_spec.rb`
Expected: no offenses (fix any that appear)

- [ ] **Step 6: Commit**

```bash
git add app/domains/re_act/agents/tools/start_task.rb spec/domains/re_act/agents/tools/start_task_spec.rb
git commit -m "✨ ReAct::Tools::StartTask — spawn independent AssistantAgent task-chats"
```

---

### Task 2: `ReAct::Tools::ResumeTask`

**Files:**
- Create: `app/domains/re_act/agents/tools/resume_task.rb`
- Test: `spec/domains/re_act/agents/tools/resume_task_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Task.for_account(account).find_by(id:)`, `task.root_chat` (existing); `ReAct.run`; `TaskScheduler#record_outcome`; `Application::ApplyDecision::APPROVE` (existing constant, `"approve"`).
- Produces: `ReAct::Tools::ResumeTask.new` — `name == "resume_task"`, `schema == {handle: {type: :integer, ...required: true}, response: {type: :string, ...required: true}}`, `#call(context:, handle:, response:)` → `Success("task #<id>: ...")` or `Failure[:tool_error, "no task #<handle> for this account"]`.

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/resume_task_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::ResumeTask do
  include Dry::Monads[:result]

  let(:account) { create(:account) }
  let(:calling_chat) { ReAct::Chat.create!(agent: "task_manager", goal: "t", account:, depth: 0, status: :pending) }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(
      chat: calling_chat, user: account, agent_name: "task_manager", depth: 0, run_at: Time.zone.now
    )
  end
  let(:tool) { described_class.new }

  def parked_task(status: "awaiting_confirmation")
    child = ReAct.spawn(ReAct::AssistantAgent, goal: "start Neil", account:)
    child.update!(status:)
    ReAct::Task.create!(account_id: account.id, root_chat: child, status: :parked, label: "Start Neil with Alice?")
  end

  it_behaves_like "a ReAct tool port"

  describe "#call" do
    it "returns a tool_error for an unknown handle" do
      result = tool.call(context: tool_context, handle: -1, response: "yes")
      expect(result).to eq(Failure[:tool_error, "no task #-1 for this account"])
    end

    it "returns a tool_error for a handle belonging to another account" do
      other_account = create(:account)
      other_chat    = ReAct.spawn(ReAct::AssistantAgent, goal: "x", account: other_account)
      other_task    = ReAct::Task.create!(account_id: other_account.id, root_chat: other_chat, label: "x")

      result = tool.call(context: tool_context, handle: other_task.id, response: "yes")
      expect(result).to eq(Failure[:tool_error, "no task ##{other_task.id} for this account"])
    end

    context "when the task is awaiting_confirmation" do
      it "normalizes an affirmative response to the canonical approve decision" do
        task = parked_task
        allow(ReAct).to receive(:run).and_return({status: :completed, message: "Started."})

        tool.call(context: tool_context, handle: task.id, response: "yes")

        expect(ReAct).to have_received(:run)
          .with(chat: task.root_chat, run_at: tool_context.run_at, message: "approve")
      end

      it "passes a denial reason through untouched" do
        task = parked_task
        allow(ReAct).to receive(:run).and_return({status: :completed, message: "Cancelled."})

        tool.call(context: tool_context, handle: task.id, response: "no, she's on leave")

        expect(ReAct).to have_received(:run)
          .with(chat: task.root_chat, run_at: tool_context.run_at, message: "no, she's on leave")
      end
    end

    context "when the task is awaiting_input" do
      it "passes the free-text answer through untouched" do
        task = parked_task(status: "awaiting_input")
        allow(ReAct).to receive(:run).and_return({status: :completed, message: "Booked."})

        tool.call(context: tool_context, handle: task.id, response: "Dana Ruiz")

        expect(ReAct).to have_received(:run)
          .with(chat: task.root_chat, run_at: tool_context.run_at, message: "Dana Ruiz")
      end
    end

    it "updates the Task row from the resulting envelope" do
      task = parked_task
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Started with Dana."})

      tool.call(context: tool_context, handle: task.id, response: "yes")

      expect(task.reload).to be_done
    end

    it "returns a success observation naming the task and its outcome" do
      task = parked_task
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Started with Dana."})

      result = tool.call(context: tool_context, handle: task.id, response: "yes")
      expect(result).to eq(Success("task ##{task.id}: completed — Started with Dana."))
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/resume_task_spec.rb`
Expected: FAIL with `NameError: uninitialized constant ReAct::Tools::ResumeTask`

- [ ] **Step 3: Write the implementation**

```ruby
# app/domains/re_act/agents/tools/resume_task.rb
# frozen_string_literal: true

module ReAct
  module Tools
    # Resumes a task previously started by start_task. Normalizes an
    # affirmative reply to the canonical "approve" decision ONLY when the
    # target chat is awaiting_confirmation — mirrors ChatJob#normalize_decision
    # exactly (ChatJob::AFFIRMATIVE), ported rather than reinvented (design
    # 2026-08-07-react-task-manager-agent-design.md §4). An awaiting_input
    # chat's free-text answer passes through untouched, same as ChatJob today.
    class ResumeTask < Domain::Ports::Tool
      include Dry::Monads[:result]

      # Anchored — mirrors ChatJob::AFFIRMATIVE / TaskScheduler::AFFIRMATIVE.
      AFFIRMATIVE = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i

      def name = "resume_task"

      def description
        "Resumes a task started by start_task with the staff's reply, verbatim. " \
          "Use the handle from start_task's or list_tasks' output."
      end

      def schema
        {
          handle: {type: :integer, description: "The task's id, from start_task/list_tasks", required: true},
          response: {type: :string, description: "The staff's reply, verbatim", required: true}
        }
      end

      def call(context:, handle:, response:)
        account = context.chat.account
        task    = Task.for_account(account).find_by(id: handle)
        return Failure[:tool_error, "no task ##{handle} for this account"] unless task

        chat     = task.root_chat
        message  = normalize(response, chat)
        envelope = ReAct.run(chat:, run_at: context.run_at, message:)
        TaskScheduler.new(account:).record_outcome(task:, envelope:)
        Success("task ##{task.id}: #{summary(envelope)}")
      end

      private

      def normalize(response, chat)
        return response unless chat.status == "awaiting_confirmation"

        AFFIRMATIVE.match?(response.to_s) ? Application::ApplyDecision::APPROVE : response
      end

      def summary(envelope)
        "#{envelope[:status]} — #{envelope[:message] || envelope[:options]}"
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/resume_task_spec.rb`
Expected: PASS (13 examples: 6 from the shared "a ReAct tool port" group, 7 explicit)

- [ ] **Step 5: Rubocop**

Run: `with-rvm bin/rubocop app/domains/re_act/agents/tools/resume_task.rb spec/domains/re_act/agents/tools/resume_task_spec.rb`
Expected: no offenses (fix any that appear)

- [ ] **Step 6: Commit**

```bash
git add app/domains/re_act/agents/tools/resume_task.rb spec/domains/re_act/agents/tools/resume_task_spec.rb
git commit -m "✨ ReAct::Tools::ResumeTask — resume a task-chat with normalized decisions"
```

---

### Task 3: `ReAct::Tools::ListTasks`

**Files:**
- Create: `app/domains/re_act/agents/tools/list_tasks.rb`
- Test: `spec/domains/re_act/agents/tools/list_tasks_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Task.for_account(account).open` (existing scope); `chat.messages.by(:user).untagged` (existing scope); `Infrastructure::ResponseGate.response_to_options?(reply, option_labels)` (existing, `app/domains/re_act/services/infrastructure/response_gate.rb`); `chat.tree`, `chat.pending_tool_call` (existing, `ReAct::Chat`).
- Produces: `ReAct::Tools::ListTasks.new` — `name == "list_tasks"`, `schema == {}`, `#call(context:)` → `Success(String)` (never fails).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/tools/list_tasks_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::ListTasks do
  include Dry::Monads[:result]

  let(:account) { create(:account) }
  let(:tool) { described_class.new }

  def calling_chat_with_message(message)
    chat = ReAct::Chat.create!(agent: "task_manager", goal: "t", account:, depth: 0, status: :pending)
    chat.messages.by(:user).create!(content: message)
    chat
  end

  let(:calling_chat) { calling_chat_with_message("yes") }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(
      chat: calling_chat, user: account, agent_name: "task_manager", depth: 0, run_at: Time.zone.now
    )
  end

  it_behaves_like "a ReAct tool port"

  describe "#call" do
    it "reports no open tasks when the account has none" do
      expect(tool.call(context: tool_context)).to eq(Success("no open tasks"))
    end

    it "lists an open task with its status and label" do
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: "t", account:)
      task = ReAct::Task.create!(account_id: account.id, root_chat: chat, status: :active, label: "queue Carl")

      result = tool.call(context: tool_context)
      expect(result).to eq(Success("task ##{task.id}: active — queue Carl"))
    end

    it "flags a parked task the current message matches, via the ported ResponseGate" do
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: "start Neil", account:)
      chat.update!(status: "awaiting_confirmation")
      task = ReAct::Task.create!(
        account_id: account.id, root_chat: chat, status: :parked, label: "Start Neil with Alice?"
      )
      allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(true)

      result = tool.call(context: tool_context)

      expect(result).to eq(Success("task ##{task.id}: parked — Start Neil with Alice? (matches_current_message: true)"))
      expect(ReAct::Infrastructure::ResponseGate)
        .to have_received(:response_to_options?).with("yes", %w[Approve Deny])
    end

    it "does not compute a match hint for a task that isn't parked" do
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: "t", account:)
      ReAct::Task.create!(account_id: account.id, root_chat: chat, status: :active, label: "queue Carl")
      expect(ReAct::Infrastructure::ResponseGate).not_to receive(:response_to_options?)

      tool.call(context: tool_context)
    end

    it "excludes done and cancelled tasks" do
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: "t", account:)
      ReAct::Task.create!(account_id: account.id, root_chat: chat, status: :done, label: "gone")

      expect(tool.call(context: tool_context)).to eq(Success("no open tasks"))
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/list_tasks_spec.rb`
Expected: FAIL with `NameError: uninitialized constant ReAct::Tools::ListTasks`

- [ ] **Step 3: Write the implementation**

```ruby
# app/domains/re_act/agents/tools/list_tasks.rb
# frozen_string_literal: true

module ReAct
  module Tools
    # Read-only: lists the account's open tasks with a deterministic hint for
    # whether the CURRENT staff message answers a parked one — the same ported
    # ResponseGate TaskScheduler#answers? already uses in production (design
    # 2026-08-07-react-task-manager-agent-design.md §4). The manager calls this
    # before deciding between resume_task and start_task.
    class ListTasks < Domain::Ports::Tool
      include Dry::Monads[:result]

      CONFIRM_LABELS   = %w[Approve Deny].freeze
      PENDING_STATUSES = %w[awaiting_confirmation awaiting_input].freeze

      def name = "list_tasks"

      def description
        "Read-only: lists this account's open tasks (active or parked), each with a " \
          "matches_current_message hint for whether the CURRENT staff message likely " \
          "answers it. Call this whenever a reply could be answering something pending, " \
          "before deciding between resume_task and start_task."
      end

      def schema = {}

      def call(context:)
        message = current_message(context.chat)
        rows    = Task.for_account(context.chat.account).open.map { |task| row_for(task, message) }
        Success(rows.empty? ? "no open tasks" : rows.join("\n"))
      end

      private

      def current_message(chat)
        chat.messages.by(:user).untagged.order(:created_at, :id).last&.content.to_s
      end

      def row_for(task, message)
        chat = task.root_chat
        line = "task ##{task.id}: #{task.status} — #{task.label}"
        parked?(chat) ? "#{line} (matches_current_message: #{matches?(message, chat)})" : line
      end

      def parked?(chat)
        chat.status == "awaiting_confirmation" || chat.status == "awaiting_input" ||
          (chat.status == "blocked" && pending_descendant?(chat))
      end

      def pending_descendant?(chat)
        chat.tree.any? { |c| PENDING_STATUSES.include?(c.status) }
      end

      def matches?(message, chat)
        Infrastructure::ResponseGate.response_to_options?(message, option_labels(chat))
      end

      def option_labels(chat)
        pending = chat.tree.find { |c| PENDING_STATUSES.include?(c.status) } || chat
        return CONFIRM_LABELS unless pending.status == "awaiting_input"

        Array(pending.pending_tool_call&.arguments&.dig("options"))
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/list_tasks_spec.rb`
Expected: PASS (11 examples: 6 from the shared "a ReAct tool port" group, 5 explicit)

- [ ] **Step 5: Rubocop**

Run: `with-rvm bin/rubocop app/domains/re_act/agents/tools/list_tasks.rb spec/domains/re_act/agents/tools/list_tasks_spec.rb`
Expected: no offenses (fix any that appear)

- [ ] **Step 6: Commit**

```bash
git add app/domains/re_act/agents/tools/list_tasks.rb spec/domains/re_act/agents/tools/list_tasks_spec.rb
git commit -m "✨ ReAct::Tools::ListTasks — deterministic open-task listing with a match hint"
```

---

### Task 4: `ReAct::TaskManagerAgent`

**Files:**
- Create: `app/domains/re_act/agents/task_manager_agent.rb`
- Test: `spec/domains/re_act/agents/task_manager_agent_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::StartTask`, `ReAct::Tools::ResumeTask`, `ReAct::Tools::ListTasks` (Tasks 1-3); `ReAct::Agents::Base` DSL (`agent_name`, `description`, `model`, `role`, `elicitation`, `tool`, `policy` — existing, `app/domains/re_act/services/agents/base.rb`); `ReAct::Elicitation::ZERO_BUDGET` (existing constant).
- Produces: `ReAct::TaskManagerAgent` registered in `ReAct::Agents::Registry` under `"task_manager"`; `ReAct::TaskManagerAgent.find_chat(account:)` (inherited from `Agents::Base`) usable by Task 5's job.

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/agents/task_manager_agent_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::TaskManagerAgent do
  it "answers .config with the expected name, model, and policy" do
    config = described_class.config
    expect(config).to be_a(ReAct::Domain::AgentConfig)
    expect(config.name).to eq("task_manager")
    expect(config.model).to eq("deepseek-v4-pro")
    expect(config.provider).to eq(:deepseek)
    expect(config.assume_model_exists).to be(true)
    expect(config.policy.max_steps).to eq(6)
  end

  it "carries exactly the three task tools and delegates to no sub-agent" do
    tools = described_class.config.tools
    expect(tools.map(&:name)).to contain_exactly("start_task", "resume_task", "list_tasks")
    expect(described_class.sub_agent_refs).to eq([])
  end

  it "has no confirmable or delegation tools — the manager itself never suspends" do
    described_class.config.tools.each do |tool|
      expect(tool.confirmable?).to be(false)
      expect(tool.delegation?).to be(false)
    end
  end

  it "uses the zero-budget elicitation prompt — it never asks directly, only relays" do
    expect(described_class.config.elicitation_prompt).to eq(ReAct::Elicitation::ZERO_BUDGET)
  end

  it "names every registered tool in its role prompt" do
    described_class.config.tools.each do |tool|
      expect(described_class.config.role_prompt).to include(tool.name),
        "role prompt no longer mentions tool '#{tool.name}'"
    end
  end

  it "is registered in the Agent Registry" do
    expect(ReAct::Agents::Registry.resolve("task_manager")).to eq(described_class)
  end

  it "passes the registry's elicitation contract lint alongside every other agent" do
    expect { ReAct::Agents::Registry.lint! }.not_to raise_error
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/task_manager_agent_spec.rb`
Expected: FAIL with `NameError: uninitialized constant ReAct::TaskManagerAgent`

- [ ] **Step 3: Write the implementation**

```ruby
# app/domains/re_act/agents/task_manager_agent.rb
# frozen_string_literal: true

module ReAct
  # Narrates and juggles multiple staff requests in flight at once, by
  # spawning/resuming independent AssistantAgent task-chats through
  # start_task/resume_task/list_tasks rather than sub_agent delegation — see
  # docs/superpowers/specs/2026-08-07-react-task-manager-agent-design.md.
  # AssistantAgent, ChatJob, and TaskScheduler are untouched by this agent;
  # it is a standalone alternative entry point (ReAct::TaskManagerJob), not
  # wired into Assistant::ChatChannel.
  class TaskManagerAgent < Agents::Base
    agent_name "task_manager"
    description "Care Connect task manager — narrates and juggles multiple staff " \
                "requests in flight at once, each run independently by the assistant."
    # Same root model AssistantAgent uses (see its own model comment for the
    # four-way live comparison that chose it) — reused here as a starting
    # point, NOT independently validated for this agent's narration/task-
    # tracking behavior. Needs its own live eval before any production use
    # (design doc §8, "Manager prompt fragility").
    model "deepseek-v4-pro", provider: :deepseek, assume_model_exists: true

    role <<~ROLE
      You are the Care Connect task manager. Staff message you with requests —
      bookings, queueing, lookups, anything the assistant handles. You never do
      the work yourself: you track each request as a TASK and hand it to
      start_task, which runs it immediately and tells you whether it finished or
      is waiting on a confirmation or a question.

      When a new staff message could be answering something you already
      mentioned as pending, call list_tasks first — it tells you which open task
      (if any) the message most likely answers, via matches_current_message. A
      true match → resume_task with that task's handle and the staff's message
      verbatim as the response. No match, or nothing pending → start_task with
      the message verbatim as the request.

      After every start_task/resume_task call, tell the staff member in your own
      words what happened — completed work in plain language, or the exact
      pending question/confirmation if it parked. If other tasks are still open
      when you reply, mention them briefly so nothing gets forgotten.
    ROLE

    elicitation ReAct::Elicitation::ZERO_BUDGET

    tool Tools::StartTask.new
    tool Tools::ResumeTask.new
    tool Tools::ListTasks.new

    policy max_steps: 6
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/task_manager_agent_spec.rb`
Expected: PASS (7 examples)

- [ ] **Step 5: Run the full ReAct domain suite to confirm no drift on shared registry state**

Run: `with-rvm bin/rspec spec/domains/re_act`
Expected: PASS, no new failures (in particular `agents/registry_spec.rb` and `agents/assistant_agent_spec.rb`, since both exercise the shared `Registry.lint!` this new agent now also participates in)

- [ ] **Step 6: Rubocop**

Run: `with-rvm bin/rubocop app/domains/re_act/agents/task_manager_agent.rb spec/domains/re_act/agents/task_manager_agent_spec.rb`
Expected: no offenses (fix any that appear)

- [ ] **Step 7: Commit**

```bash
git add app/domains/re_act/agents/task_manager_agent.rb spec/domains/re_act/agents/task_manager_agent_spec.rb
git commit -m "✨ ReAct::TaskManagerAgent — LLM-narrated task juggling over start/resume/list_tasks"
```

---

### Task 5: `ReAct::TaskManagerJob`

**Files:**
- Create: `app/domains/re_act/jobs/task_manager_job.rb`
- Test: `spec/domains/re_act/jobs/task_manager_job_spec.rb`

**Interfaces:**
- Consumes: `ReAct::TaskManagerAgent` (Task 4); `ReAct::TaskManagerAgent.find_chat(account:)`, `ReAct.spawn`, `ReAct.run` (existing facade).
- Produces: `ReAct::TaskManagerJob.new.perform(account_id, message)` → the `ReAct.run` envelope `Hash`. Not enqueued from anywhere yet (no `ChatChannel` wiring, per Global Constraints).

- [ ] **Step 1: Write the failing spec**

```ruby
# spec/domains/re_act/jobs/task_manager_job_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::TaskManagerJob do
  let(:account) { create(:account) }

  before { allow(ReAct).to receive(:run).and_return({status: :completed, message: "Queued Carl."}) }

  it "spawns a fresh TaskManagerAgent chat on the first message" do
    described_class.new.perform(account.id, "queue Carl for a haircut")

    chat = ReAct::Chat.sole
    expect(chat.agent).to eq("ReAct::TaskManagerAgent")
    expect(chat.goal).to eq(described_class::GOAL)
    expect(chat.account).to eq(account)
    expect(ReAct).to have_received(:run)
      .with(chat:, run_at: kind_of(Time), message: "queue Carl for a haircut")
  end

  it "reuses the account's engaged manager chat on later turns" do
    chat = ReAct.spawn(ReAct::TaskManagerAgent, goal: described_class::GOAL, account:)
    chat.messages.create!(role: "assistant", content: "Queued Carl.", created_at: 5.minutes.ago)

    described_class.new.perform(account.id, "now start his session")

    expect(ReAct::Chat.sole).to eq(chat)
    expect(ReAct).to have_received(:run)
      .with(chat:, run_at: kind_of(Time), message: "now start his session")
  end

  it "returns the run envelope" do
    result = described_class.new.perform(account.id, "queue Carl for a haircut")
    expect(result).to eq({status: :completed, message: "Queued Carl."})
  end

  it "keeps two accounts' manager chats independent" do
    other_account = create(:account)

    described_class.new.perform(account.id, "queue Carl")
    described_class.new.perform(other_account.id, "queue Dana")

    expect(ReAct::Chat.where(account:).count).to eq(1)
    expect(ReAct::Chat.where(account: other_account).count).to eq(1)
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/task_manager_job_spec.rb`
Expected: FAIL with `NameError: uninitialized constant ReAct::TaskManagerJob`

- [ ] **Step 3: Write the implementation**

```ruby
# app/domains/re_act/jobs/task_manager_job.rb
# frozen_string_literal: true

module ReAct
  # Standalone entry point for TaskManagerAgent (design
  # docs/superpowers/specs/2026-08-07-react-task-manager-agent-design.md).
  # Not wired to Assistant::ChatChannel — ChatJob remains the sole live
  # production path. One persistent root chat per account, found or spawned
  # fresh; the manager's own turn never suspends (no confirmable/elicitation
  # tools of its own — see ReAct::TaskManagerAgent), so unlike ChatJob there
  # is no reset/resume/suspension branching to handle here.
  class TaskManagerJob < ApplicationJob
    queue_as :re_act
    retry_on RubyLLM::BadRequestError, wait: :polynomially_longer, attempts: 3

    GOAL = "Open-ended staff task-management conversation"

    def perform(account_id, message)
      account      = Account.find(account_id)
      organization = account.current_tenant

      organization.switch do
        chat = TaskManagerAgent.find_chat(account:) || ReAct.spawn(TaskManagerAgent, goal: GOAL, account:)
        ReAct.run(chat:, run_at: Time.zone.now, message:)
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/task_manager_job_spec.rb`
Expected: PASS (4 examples)

- [ ] **Step 5: Run the full ReAct domain suite one more time**

Run: `with-rvm bin/rspec spec/domains/re_act`
Expected: PASS, no new failures anywhere (confirms `ChatJob`/`TaskScheduler`/`AssistantAgent` specs are untouched by this addition, per Global Constraints)

- [ ] **Step 6: Rubocop**

Run: `with-rvm bin/rubocop app/domains/re_act/jobs/task_manager_job.rb spec/domains/re_act/jobs/task_manager_job_spec.rb`
Expected: no offenses (fix any that appear)

- [ ] **Step 7: Commit**

```bash
git add app/domains/re_act/jobs/task_manager_job.rb spec/domains/re_act/jobs/task_manager_job_spec.rb
git commit -m "✨ ReAct::TaskManagerJob — standalone entry point for TaskManagerAgent"
```
