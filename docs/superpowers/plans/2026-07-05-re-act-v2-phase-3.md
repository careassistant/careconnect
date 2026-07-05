# ReAct v2 Phase 3 (ruby_llm Integration) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the five Phase 2 container placeholders (`registry`, `gate`, `session_factory`, `signal_factory`, `projection`) with real adapters backed by the shared `assistant_*` tables, add the GoodJob entry point and `ReAct.run`/`ReAct.spawn` facade, and prove the loop live against Mistral via a VCR smoke test.

**Architecture:** Two stages. **3a — shared persistence:** additive migrations on the `assistant_*` tables, a shared status-enum superset, four ReAct model classes pointing at those tables, and the real `TrajectoryProjection`; gated on the entire existing suite staying green. **3b — runtime:** `ActionContract`, `SuspendingGate`, `RedisFenceSignal`, the halt-enforcing `RubyLlmToolAdapter`, `ActsAsChatSession`, the class-name `Resolver`, facade, job, demo tools, and the smoke test. The already-written `RunAgent` loop does not change.

**Tech Stack:** Rails 8 (`ActiveRecord::Migration[8.0]`), ruby_llm 1.14.1 (`acts_as_chat` + tool halt), dry-monads/dry-struct/dry-container/dry-auto_inject (present), dry-validation (added here), Redis, GoodJob, RSpec + VCR (`mistral-small-latest`), ros-apartment (test tenant `acme-test-01` always active).

**Source spec:** `docs/superpowers/specs/2026-07-05-re-act-v2-phase-3-design.md` (authority for this slice) over `docs/re_act/re_act_specification_v2.md` v2.2 (authority for semantics).

## Global Constraints

- **Ruby commands need RVM:** prefix every ruby command with `with-rvm` (e.g. `rtk proxy with-rvm bin/rspec …`). Never call `bin/rspec`/`bundle` bare.
- **Token filter:** prefix shell commands with `rtk` (`rtk proxy with-rvm bin/rspec` for rspec, `rtk proxy with-rvm bin/rubocop` for rubocop).
- **Git:** per CLAUDE.md, do NOT `git commit` without explicit user confirmation in the session. At execution start, ask the user once: "May I commit per-task as this plan specifies?" If declined, skip every commit step and report; `git add` is always fine.
- **RuboCop** on every changed file before its commit; fix offenses.
- **Freeze constants**; prefer symbols for hash defaults.
- **Test tenant:** specs run inside `acme-test-01` automatically (`spec/support/database_cleaner.rb`); the `Organization.create!(name: "Acme", tenant_name: TENANT_NAME)` row exists suite-wide; `create(:account)` auto-affiliates to it, so `account.current_tenant` returns the Acme org.
- **Dependency rule (spec §3):** nothing under `app/domains/re_act/services/domain/` or `application/` may reference ruby_llm, Redis, or ActiveRecord — except `application/contracts/` gaining `dry-validation`. AR/Redis/ruby_llm live only under `models/`, `jobs/`, `services/infrastructure/`.
- **After each stage** (Tasks 6 and 16): run `graphify update .` to refresh the knowledge graph.
- **Do not modify** `RunAgent`, `EnvelopeBuilder`, `Prompt`, `AtomicSignal`, domain objects, or any Phase 0–2 spec (except `container_spec.rb`, which this plan updates key-by-key).

---

## Stage 3a — Shared Persistence

### Task 1: Migration — ReAct columns on the assistant tables

**Files:**
- Create: `db/migrate/<timestamp>_add_re_act_columns_to_assistant_tables.rb` (generate the timestamp with the rails generator)

**Interfaces:**
- Produces columns later tasks rely on: `assistant_chats.spawning_tool_call_id` (bigint FK → `assistant_tool_calls`), `assistant_chats.depth` (integer, default 0, null: false), `assistant_chats.goal` (text), `assistant_messages.tool_success` (boolean, nullable — nullable is load-bearing: nil means "no real execution result").

- [ ] **Step 1: Generate the migration**

Run: `rtk proxy with-rvm bin/rails generate migration AddReActColumnsToAssistantTables`
Expected: creates `db/migrate/<timestamp>_add_re_act_columns_to_assistant_tables.rb`

- [ ] **Step 2: Write the migration**

Replace the generated file's contents with:

```ruby
# frozen_string_literal: true

# ReAct v2 Phase 3 (design §3.1): the ReAct module shares the assistant_*
# tables. Additive only. The spec's check constraint and NOT NULL owner are
# enforced at the ReAct::Chat model level instead — Assistant rows (children
# with parent_id and no spawning tool call, chats without accounts) must
# remain valid.
class AddReActColumnsToAssistantTables < ActiveRecord::Migration[8.0]
  def change
    add_reference :assistant_chats, :spawning_tool_call,
      foreign_key: {to_table: :assistant_tool_calls}, index: true, null: true
    add_column :assistant_chats, :depth, :integer, default: 0, null: false
    add_column :assistant_chats, :goal, :text
    add_column :assistant_messages, :tool_success, :boolean
  end
end
```

- [ ] **Step 3: Run the migration (dev + test)**

Run: `rtk proxy with-rvm bin/rails db:migrate && RAILS_ENV=test rtk proxy with-rvm bin/rails db:migrate`
Expected: migrates every tenant schema + public (ros-apartment migrates all tenants); `db/schema.rb` gains the four columns.

- [ ] **Step 4: Verify rollback is clean, then re-migrate**

Run: `rtk proxy with-rvm bin/rails db:rollback && rtk proxy with-rvm bin/rails db:migrate`
Expected: both succeed (reversible `change`).

- [ ] **Step 5: Quick suite sanity — assistant model specs still green**

Run: `rtk proxy with-rvm bin/rspec spec/models/assistant spec/domains 2>/dev/null || rtk proxy with-rvm bin/rspec spec`
(If there is no `spec/models/assistant` directory, run the targeted set: `rtk proxy with-rvm bin/rspec $(rtk grep -rl "Assistant::Chat" spec --include="*_spec.rb" | tr '\n' ' ')`.)
Expected: green — columns are additive.

- [ ] **Step 6: Commit**

```bash
rtk git add db/migrate db/schema.rb
rtk git commit -m "🗃️ ReAct Phase 3a: additive ReAct columns on assistant tables (design §3.1)"
```

---

### Task 2: Shared status superset — `Assistant::Chat::STATUSES`

**Files:**
- Modify: `app/domains/assistant/models/chat.rb:17` (the `enum :status` line)
- Test: `spec/domains/assistant/` or wherever `Assistant::Chat` specs live (verify via `rtk grep -rl "Assistant::Chat" spec`); add the new spec to `spec/models/assistant/chat_statuses_spec.rb` if no chat spec file exists

**Interfaces:**
- Produces: `Assistant::Chat::STATUSES` — frozen `Hash{Symbol => Integer}`, the single source of truth both models' enums build from. Later tasks reference it verbatim:
  `{open: 0, active: 1, closed: 2, error: 3, pending: 4, running: 5, blocked: 6, awaiting_confirmation: 7, awaiting_input: 8, paused: 9, completed: 10, failed: 11, halted: 12}`
- Assistant's existing prefixed API (`status_open?`, `status_closed!`, `Chat.status_open`) is unchanged.

- [ ] **Step 1: Write the failing spec**

Create (or extend the existing Assistant chat spec with) `spec/models/assistant/chat_statuses_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Chat do
  describe "STATUSES (shared with ReAct — design §3.2)" do
    it "keeps the original four assistant values stable" do
      expect(described_class::STATUSES).to include(open: 0, active: 1, closed: 2, error: 3)
    end

    it "adds the ReAct §5.2 states on fixed integers" do
      expect(described_class::STATUSES).to include(
        pending: 4, running: 5, blocked: 6, awaiting_confirmation: 7,
        awaiting_input: 8, paused: 9, completed: 10, failed: 11, halted: 12
      )
    end

    it "is frozen" do
      expect(described_class::STATUSES).to be_frozen
    end

    it "keeps the prefixed assistant API working" do
      chat = described_class.create!
      expect(chat.status_open?).to be(true)
      chat.status_closed!
      expect(chat.reload.status_closed?).to be(true)
    end
  end
end
```

- [ ] **Step 2: Run it to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/models/assistant/chat_statuses_spec.rb`
Expected: FAIL — `uninitialized constant Assistant::Chat::STATUSES`

- [ ] **Step 3: Implement**

In `app/domains/assistant/models/chat.rb`, replace:

```ruby
    enum :status, {open: 0, active: 1, closed: 2, error: 3}, prefix: true
```

with:

```ruby
    # Shared with ReAct::Chat (same table — ReAct v2 Phase 3 design §3.2).
    # Both models build their enum from this superset so neither can read an
    # unmapped integer. 0–3 are Assistant's own; 4–12 are the ReAct §5.2
    # states (inert here); :closed is shared by both domains.
    STATUSES = {
      open: 0, active: 1, closed: 2, error: 3,
      pending: 4, running: 5, blocked: 6, awaiting_confirmation: 7,
      awaiting_input: 8, paused: 9, completed: 10, failed: 11, halted: 12
    }.freeze

    enum :status, STATUSES, prefix: true
```

- [ ] **Step 4: Run the spec + every spec touching Assistant::Chat**

Run: `rtk proxy with-rvm bin/rspec spec/models/assistant/chat_statuses_spec.rb $(rtk grep -rl "Assistant::Chat" spec --include="*_spec.rb" | tr '\n' ' ')`
Expected: PASS

- [ ] **Step 5: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/assistant/models/chat.rb spec/models/assistant/chat_statuses_spec.rb
rtk git add app/domains/assistant/models/chat.rb spec/models/assistant/chat_statuses_spec.rb
rtk git commit -m "✨ ReAct Phase 3a: shared status superset on Assistant::Chat (design §3.2)"
```

---

### Task 3: `ReAct::AIModel`, `ReAct::ToolCall`, `ReAct::Message`

**Files:**
- Create: `app/domains/re_act/models/ai_model.rb`, `app/domains/re_act/models/tool_call.rb`, `app/domains/re_act/models/message.rb`
- Test: `spec/domains/re_act/models/message_spec.rb`

`app/domains/re_act/models/` is a new autoload root — the app's domain convention (`config/application.rb`) makes every subdirectory of `app/domains/re_act/` an autoload root for the `ReAct` namespace (exactly like `assistant/models/` → `Assistant::Chat`). No config change needed.

**Interfaces:**
- Produces: `ReAct::AIModel` (table `assistant_ai_models`), `ReAct::ToolCall` (table `assistant_tool_calls`, unique `tool_call_id` string column), `ReAct::Message` (table `assistant_messages`; `role` string; `tool_success` boolean; `tool_calls` association returning `ReAct::ToolCall`; `parent_tool_call` for tool-result rows; `chat` returning `ReAct::Chat` — defined next task).
- Consumes: Task 1 columns.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Message do
  let(:chat) { ReAct::Chat.create!(account: create(:account), goal: "g", status: :pending) }

  it "persists to assistant_messages and returns ReAct classes from associations" do
    message = chat.messages.create!(role: "assistant", content: "thinking")
    tool_call = message.tool_calls.create!(tool_call_id: "tc-1", name: "lookup", arguments: {"city" => "Paris"})

    expect(described_class.table_name).to eq("assistant_messages")
    expect(message).to be_a(described_class)
    expect(tool_call).to be_a(ReAct::ToolCall)
    expect(message.chat).to be_a(ReAct::Chat)
  end

  it "links a tool-result row to its ToolCall via parent_tool_call" do
    message = chat.messages.create!(role: "assistant", content: "calling")
    tool_call = message.tool_calls.create!(tool_call_id: "tc-2", name: "lookup", arguments: {})
    result = chat.messages.create!(role: "tool", content: "ok", parent_tool_call: tool_call, tool_success: true)

    expect(result.reload.parent_tool_call).to eq(tool_call)
    expect(result.tool_success).to be(true)
  end

  it "is readable as an Assistant::Message on the same row (shared table)" do
    message = chat.messages.create!(role: "user", content: "hi")
    expect(Assistant::Message.find(message.id).content).to eq("hi")
  end
end
```

Note: this spec references `ReAct::Chat` (Task 4). Write both specs now if convenient, but this task's implementation only creates the three files below; run this spec at the end of **Task 4** if `ReAct::Chat` doesn't exist yet. Alternatively substitute `Assistant::Chat.create!` for row creation here and flip to `ReAct::Chat` in Task 4 — the committed version must use `ReAct::Chat` as shown.

- [ ] **Step 2: Implement the three models**

`app/domains/re_act/models/ai_model.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # ReAct's own model object over the shared assistant_ai_models table
  # (ReAct v2 Phase 3 design §1 decision 1).
  class AIModel < ApplicationRecord
    self.table_name = "assistant_ai_models"

    acts_as_model chats: :chats,
      chat_class: "ReAct::Chat",
      chats_foreign_key: :assistant_ai_model_id
  end
end
```

`app/domains/re_act/models/tool_call.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  class ToolCall < ApplicationRecord
    self.table_name = "assistant_tool_calls"

    acts_as_tool_call message: :message,
      message_class: "ReAct::Message",
      message_foreign_key: :assistant_message_id,
      result_foreign_key: :assistant_tool_call_id
  end
end
```

`app/domains/re_act/models/message.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # Minimal acts_as_message wiring over assistant_messages. None of
  # Assistant::Message's broadcast/compaction behavior belongs here.
  class Message < ApplicationRecord
    self.table_name = "assistant_messages"

    acts_as_message chat: :chat,
      chat_class: "ReAct::Chat",
      chat_foreign_key: :assistant_chat_id,
      tool_calls: :tool_calls,
      tool_call_class: "ReAct::ToolCall",
      tool_calls_foreign_key: :assistant_message_id,
      model: :ai_model,
      model_class: "ReAct::AIModel",
      model_foreign_key: :assistant_ai_model_id

    # acts_as_message derives parent_tool_call's FK from the association name
    # ("tool_call_id"), which doesn't match our column — same workaround as
    # Assistant::Message.
    belongs_to :parent_tool_call,
      class_name: "ReAct::ToolCall",
      foreign_key: :assistant_tool_call_id,
      optional: true
  end
end
```

- [ ] **Step 3: Boot check**

Run: `rtk proxy with-rvm bin/rails runner 'puts ReAct::Message.table_name; puts ReAct::ToolCall.table_name; puts ReAct::AIModel.table_name'`
Expected: the three `assistant_*` table names print (Zeitwerk + acts_as wiring load cleanly). `ReAct::Chat` is not referenced yet, so its absence doesn't break loading.

- [ ] **Step 4: RuboCop + commit** (spec runs in Task 4 once `ReAct::Chat` exists)

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/models spec/domains/re_act/models
rtk git add app/domains/re_act/models spec/domains/re_act/models
rtk git commit -m "✨ ReAct Phase 3a: AIModel/ToolCall/Message over shared assistant tables (design §3.3)"
```

---

### Task 4: `ReAct::Chat`

**Files:**
- Create: `app/domains/re_act/models/chat.rb`
- Test: `spec/domains/re_act/models/chat_spec.rb` (plus run Task 3's `message_spec.rb`)

**Interfaces:**
- Produces (consumed by `RunAgent` — already written — and every 3b task):
  - unprefixed enum: `chat.running!`, `chat.paused!`, `chat.halted!`, `chat.completed!`, `chat.failed!`, `chat.awaiting_confirmation!`, `chat.closed?`, `chat.status` (string)
  - `chat.account` (owner), `chat.parent`, `chat.sub_chats`, `chat.spawning_tool_call`
  - `chat.root` (self when parentless), `chat.tree` (self + descendants), `chat.resumable?`, `chat.close!`, `chat.tree_cost` (integer token total)
  - `chat.depth`, `chat.goal`, `chat.agent` (class-name string), `chat.messages` → `ReAct::Message`

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Chat do
  let(:account) { create(:account) }

  def build_chat(**attrs)
    described_class.create!({account:, goal: "test goal", status: :pending}.merge(attrs))
  end

  describe "validations (replacing the §5.1 DB constraints — design §3.1)" do
    it "requires an account" do
      expect { described_class.create!(goal: "g", status: :pending) }
        .to raise_error(ActiveRecord::RecordInvalid, /Account/)
    end

    it "requires a goal" do
      expect { described_class.create!(account:, status: :pending) }
        .to raise_error(ActiveRecord::RecordInvalid, /Goal/)
    end

    it "requires spawning_tool_call on non-root chats" do
      root = build_chat
      expect { build_chat(parent: root, depth: 1) }
        .to raise_error(ActiveRecord::RecordInvalid, /Spawning tool call/)
    end

    it "allows a non-root chat with a spawning_tool_call" do
      root = build_chat
      message = root.messages.create!(role: "assistant", content: "delegating")
      tool_call = message.tool_calls.create!(tool_call_id: "tc-spawn", name: "sub_agent", arguments: {})
      child = build_chat(parent: root, depth: 1, spawning_tool_call: tool_call)
      expect(child).to be_persisted
    end
  end

  describe "status enum (unprefixed — design §3.2)" do
    it "walks the RunAgent transitions" do
      chat = build_chat
      chat.running!
      expect(chat.reload.status).to eq("running")
      chat.completed!
      expect(chat.reload.status).to eq("completed")
    end

    it "round-trips through Assistant::Chat on the same row" do
      chat = build_chat
      chat.running!
      expect(Assistant::Chat.find(chat.id).status_running?).to be(true)
    end
  end

  describe "#resumable?" do
    it "is true exactly for awaiting_*/paused/blocked" do
      chat = build_chat
      described_class::RESUMABLE.each do |status|
        chat.update!(status:)
        expect(chat.resumable?).to be(true), "expected #{status} to be resumable"
      end
      chat.update!(status: :completed)
      expect(chat.resumable?).to be(false)
    end
  end

  describe "#tree / #root / #close!" do
    it "closes the resumable tree, skipping completed/failed (§5.2)" do
      root = build_chat(status: :blocked)
      message = root.messages.create!(role: "assistant", content: "d")
      tc1 = message.tool_calls.create!(tool_call_id: "t1", name: "a", arguments: {})
      tc2 = message.tool_calls.create!(tool_call_id: "t2", name: "b", arguments: {})
      pending_child = build_chat(parent: root, depth: 1, spawning_tool_call: tc1, status: :awaiting_confirmation)
      done_child = build_chat(parent: root, depth: 1, spawning_tool_call: tc2, status: :completed)

      expect(pending_child.root).to eq(root)
      expect(root.tree).to contain_exactly(root, pending_child, done_child)

      root.close!

      expect(root.reload.status).to eq("closed")
      expect(pending_child.reload.status).to eq("closed")
      expect(done_child.reload.status).to eq("completed")
    end
  end

  describe "#tree_cost" do
    it "sums input+output tokens across the tree's messages" do
      chat = build_chat
      chat.messages.create!(role: "assistant", content: "x", input_tokens: 10, output_tokens: 5)
      chat.messages.create!(role: "assistant", content: "y", input_tokens: 3, output_tokens: nil)
      expect(chat.tree_cost).to eq(18)
    end
  end
end
```

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/models/chat_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Chat`

- [ ] **Step 3: Implement**

`app/domains/re_act/models/chat.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # The persisted aggregate (spec §5.2) — ReAct's own model object over the
  # shared assistant_chats table. Enum is unprefixed so RunAgent's
  # running!/paused!/halted!/completed!/failed!/closed? call sites match.
  # The §5.1 check constraint and NOT NULL owner are model-level here because
  # Assistant rows in the same table must stay valid (design §3.1).
  class Chat < ApplicationRecord
    self.table_name = "assistant_chats"

    acts_as_chat messages: :messages,
      message_class: "ReAct::Message",
      messages_foreign_key: :assistant_chat_id,
      model: :ai_model,
      model_class: "ReAct::AIModel",
      model_foreign_key: :assistant_ai_model_id

    enum :status, Assistant::Chat::STATUSES

    belongs_to :account
    belongs_to :parent, class_name: "ReAct::Chat", optional: true
    belongs_to :spawning_tool_call, class_name: "ReAct::ToolCall", optional: true
    has_many :sub_chats, class_name: "ReAct::Chat", foreign_key: :parent_id,
      inverse_of: :parent, dependent: :destroy

    validates :account, presence: true
    validates :goal, presence: true
    validate :non_root_requires_spawning_tool_call

    RESUMABLE = %w[awaiting_confirmation awaiting_input paused blocked].freeze
    TERMINAL_ON_CLOSE = %w[completed failed].freeze

    def resumable? = RESUMABLE.include?(status)

    # Host/user action — terminal archival for the whole parked tree (§5.2).
    def close!
      transaction do
        tree.each { |chat| chat.update!(status: :closed) unless TERMINAL_ON_CLOSE.include?(chat.status) }
      end
    end

    def root = parent ? parent.root : self

    def tree = [self] + sub_chats.flat_map(&:tree)

    # Token total across the tree. ruby_llm 1.14.1 has no cost API, so this
    # is tokens, not money (design §3.3 deviation).
    def tree_cost
      Message.where(assistant_chat_id: tree.map(&:id))
        .sum(Arel.sql("COALESCE(input_tokens, 0) + COALESCE(output_tokens, 0)"))
    end

    private

    def non_root_requires_spawning_tool_call
      return if parent_id.blank? || spawning_tool_call_id.present?

      errors.add(:spawning_tool_call, "is required on non-root chats")
    end
  end
end
```

- [ ] **Step 4: Run this spec plus Task 3's message spec**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/models/`
Expected: PASS (all of chat_spec + message_spec)

- [ ] **Step 5: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/models/chat.rb spec/domains/re_act/models
rtk git add app/domains/re_act/models spec/domains/re_act/models
rtk git commit -m "✨ ReAct Phase 3a: ReAct::Chat over assistant_chats — enum, tree, close! (spec §5.2)"
```

---

### Task 5: Real `TrajectoryProjection` + container `projection` key

**Files:**
- Create: `app/domains/re_act/services/infrastructure/persistence/trajectory_projection.rb`
- Modify: `app/domains/re_act/services/container.rb` (replace the `projection` placeholder)
- Modify: `spec/domains/re_act/container_spec.rb` (placeholder list shrinks)
- Test: `spec/domains/re_act/infrastructure/trajectory_projection_spec.rb`

**Interfaces:**
- Produces: `ReAct::Infrastructure::Persistence::TrajectoryProjection.from(chat)` → `ReAct::Domain::Trajectory`. Registered as `Container[:projection]` (the class itself — `RunAgent` calls `projection.from(chat)`).
- Mapping (design §3.4): assistant+tool_calls → optional `Thought` + one `Action` per tool_call; tool row with `tool_success` true/false → `Observation`; tool row with `tool_success` **nil** → **skipped** (suspension marker / not a real result — keeps the gated Action pending); last assistant-without-tools → `FinalAnswer`; mid-transcript assistant-without-tools → `Thought`; system/user/app/summary → skipped.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Persistence::TrajectoryProjection do
  let(:account) { create(:account) }
  let(:chat) { ReAct::Chat.create!(account:, goal: "find the code", status: :pending, depth: 0) }

  def steps_mod = ReAct::Domain::Steps

  def add_action(thought: "checking", tool: "lookup", args: {"city" => "Paris"}, id: SecureRandom.hex(4))
    message = chat.messages.create!(role: "assistant", content: thought)
    message.tool_calls.create!(tool_call_id: id, name: tool, arguments: args)
  end

  def add_observation(tool_call, content: "ok", success: true)
    chat.messages.create!(role: "tool", content:, parent_tool_call: tool_call, tool_success: success)
  end

  it "projects an empty chat to an empty trajectory carrying goal and depth" do
    trajectory = described_class.from(chat)
    expect(trajectory.goal).to eq("find the code")
    expect(trajectory.depth).to eq(0)
    expect(trajectory.steps).to be_empty
  end

  it "maps a full run: user skipped, thought+action, observation, final answer" do
    chat.messages.create!(role: "user", content: "find the code")
    tool_call = add_action
    add_observation(tool_call, content: "code is ZX-99")
    chat.messages.create!(role: "assistant", content: "The code is ZX-99.")

    steps = described_class.from(chat).steps
    expect(steps.map(&:class)).to eq(
      [steps_mod::Thought, steps_mod::Action, steps_mod::Observation, steps_mod::FinalAnswer]
    )
    expect(steps[1].tool_name).to eq("lookup")
    expect(steps[2].success).to be(true)
    expect(described_class.from(chat)).to be_finished
  end

  it "maps tool_success false to a failed observation (breaker food)" do
    tool_call = add_action
    add_observation(tool_call, content: "no rows matched", success: false)

    steps = described_class.from(chat).steps
    expect(steps.last).to be_a(steps_mod::Observation)
    expect(steps.last.success).to be(false)
  end

  it "skips unstamped (tool_success nil) tool rows — the gated Action stays pending" do
    tool_call = add_action(thought: "archiving")
    chat.messages.create!(role: "tool", content: "awaiting confirmation", parent_tool_call: tool_call, tool_success: nil)

    steps = described_class.from(chat).steps
    expect(steps.map(&:class)).to eq([steps_mod::Thought, steps_mod::Action])
  end

  it "omits the Thought when the assistant preamble is blank (terse models)" do
    message = chat.messages.create!(role: "assistant", content: "")
    message.tool_calls.create!(tool_call_id: "t-terse", name: "lookup", arguments: {})

    steps = described_class.from(chat).steps
    expect(steps.map(&:class)).to eq([steps_mod::Action])
  end

  it "maps a mid-transcript assistant message without tools to a Thought, not a FinalAnswer" do
    chat.messages.create!(role: "assistant", content: "let me think")
    tool_call = add_action
    add_observation(tool_call)

    steps = described_class.from(chat).steps
    expect(steps.first).to be_a(steps_mod::Thought)
    expect(described_class.from(chat)).not_to be_finished
  end

  it "surfaces invariant violations for corrupt history (observation before any action)" do
    chat.messages.create!(role: "tool", content: "orphan", tool_success: true)
    trajectory = described_class.from(chat)
    expect(trajectory.valid?).to be(false)
    expect(trajectory.violations).to include(:observation_without_action)
  end
end
```

Note: Phase 1's `Trajectory` does NOT raise on invariant breaches — it exposes `#violations` / `#valid?` (see `app/domains/re_act/services/domain/trajectory.rb`). The projection constructs and returns the trajectory either way; consulting `violations` is the resuming job's duty (Phase 4, spec §8.2).

- [ ] **Step 2: Run to verify failure**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/trajectory_projection_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Infrastructure`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Persistence
      # Message rows → domain steps (spec §5.3, design §3.4). The §4.3
      # invariants run inside Trajectory construction, so this projection IS
      # the corrupt-history detector for torn fence windows (spec §8.2).
      class TrajectoryProjection
        SKIPPED_ROLES = %w[system user app summary].freeze

        class << self
          def from(chat)
            relevant = chat.messages.order(:created_at, :id).includes(:tool_calls)
              .reject { |message| SKIPPED_ROLES.include?(message.role.to_s) }

            steps = relevant.flat_map.with_index do |message, index|
              map_message(message, last: index == relevant.size - 1)
            end

            Domain::Trajectory.new(goal: chat.goal, depth: chat.depth, steps:)
          end

          private

          def map_message(message, last:)
            case message.role.to_s
            when "assistant" then assistant_steps(message, last:)
            when "tool" then observation_steps(message)
            else []
            end
          end

          def assistant_steps(message, last:)
            return actions_with_thought(message) if message.tool_calls.any?
            return [Domain::Steps::FinalAnswer.new(text: message.content.to_s)] if last

            [Domain::Steps::Thought.new(text: message.content.to_s)]
          end

          def actions_with_thought(message)
            actions = message.tool_calls.map do |tool_call|
              Domain::Steps::Action.new(tool_name: tool_call.name, arguments: tool_call.arguments.to_h)
            end
            thought = message.content.to_s
            return actions if thought.empty?

            [Domain::Steps::Thought.new(text: thought)] + actions
          end

          # An unstamped tool row (tool_success nil) is not a real execution
          # result — it is the gate's suspension marker or a torn write. Skip
          # it so the Action stays pending (§4.3).
          def observation_steps(message)
            return [] if message.tool_success.nil?

            [Domain::Steps::Observation.new(content: message.content.to_s, success: message.tool_success)]
          end
        end
      end
    end
  end
end
```

- [ ] **Step 4: Register in the container**

In `app/domains/re_act/services/container.rb`, replace:

```ruby
    register(:projection) { raise NotImplementedError, "TrajectoryProjection arrives in Phase 3" }
```

with:

```ruby
    register(:projection) { Infrastructure::Persistence::TrajectoryProjection }
```

In `spec/domains/re_act/container_spec.rb`, remove `projection` from the placeholder list and add:

```ruby
  it "resolves the projection to the AR-backed TrajectoryProjection" do
    expect(described_class.resolve(:projection)).to eq(ReAct::Infrastructure::Persistence::TrajectoryProjection)
  end
```

- [ ] **Step 5: Run projection, container, and the untouched Phase 2 loop specs**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/`
Expected: PASS — `RunAgent` specs still inject their scripted fake projection, unaffected.

- [ ] **Step 6: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/infrastructure app/domains/re_act/services/container.rb spec/domains/re_act
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct Phase 3a: AR-backed TrajectoryProjection wired as the projection key (spec §5.3)"
```

---

### Task 6: Stage 3a gate — full suite green

**Files:** none (verification only; fixes allowed anywhere the gate exposes breakage)

- [ ] **Step 1: Run the entire spec suite**

Run: `rtk proxy with-rvm bin/rspec`
Expected: green. This is the designed hard gate: the shared-table + enum changes must not break any existing Assistant (or other) spec before 3b builds on them.

- [ ] **Step 2: If anything fails** — fix forward inside this task (the failure is by definition caused by Tasks 1–5), re-run until green. Do not start Task 7 with a red suite.

- [ ] **Step 3: Refresh the knowledge graph**

Run: `graphify update .`

- [ ] **Step 4: Commit any gate fixes**

```bash
rtk git add -A && rtk git commit -m "✅ ReAct Phase 3a gate: full suite green on shared persistence"
```

(Skip the commit if the tree is clean.)

---

## Stage 3b — Runtime

### Task 7: `dry-validation` gem + `ActionContract`

**Files:**
- Modify: `Gemfile` (after the existing `gem "dry-auto_inject", "~> 1.2"` line)
- Create: `app/domains/re_act/services/application/contracts/action_contract.rb`
- Test: `spec/domains/re_act/application/contracts/action_contract_spec.rb`

**Interfaces:**
- Produces: `ReAct::Application::Contracts::ActionContract.for(schema)` → contract instance; `#call(args_hash)` → `Success(validated_symbolized_hash) | Failure[:tool_error, message]`.
- **Phase 3 tool-schema convention** (consumed by Tasks 10 and 12's demo tools): `Ports::Tool#schema` returns a frozen hash `{param_name_symbol => {type: :string|:integer|:number|:boolean, description: "…", required: true|false}}`. `:required` defaults falsy; `:type` defaults `:string`.

- [ ] **Step 1: Add the gem**

In `Gemfile`, directly under `gem "dry-auto_inject", "~> 1.2"`, add:

```ruby
gem "dry-validation", "~> 1.10"
```

Run: `rtk proxy with-rvm bundle install`
Expected: `dry-validation` (and its `dry-schema` dependency) installed.

- [ ] **Step 2: Verify the runtime-contract API exists in the installed gem** (CLAUDE.md: never recommend an API unverified)

Run: `rtk grep -rn "def Contract" ~/.rvm/gems/ruby-3.3.7@care_connect/gems/dry-validation-*/lib/dry/validation.rb`
Expected: a `Dry::Validation.Contract` module function taking a block (builds an anonymous contract class). If the block form differs, adapt Step 4's `Dry::Validation.Contract do … end` call to the actual API before proceeding.

- [ ] **Step 3: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::Contracts::ActionContract do
  include Dry::Monads[:result]

  let(:schema) do
    {
      city: {type: :string, description: "City name", required: true},
      limit: {type: :integer, description: "Max rows", required: false}
    }.freeze
  end

  subject(:contract) { described_class.for(schema) }

  it "passes valid args through, symbolized" do
    expect(contract.call("city" => "Paris", "limit" => 3)).to eq(Success(city: "Paris", limit: 3))
  end

  it "fails on a missing required key with the errors in the message" do
    result = contract.call("limit" => 3)
    expect(result).to be_failure
    reason, message = result.failure
    expect(reason).to eq(:tool_error)
    expect(message).to include("city")
  end

  it "fails on a type mismatch" do
    expect(contract.call("city" => "Paris", "limit" => "many")).to be_failure
  end

  it "tolerates an absent optional key" do
    expect(contract.call("city" => "Paris")).to eq(Success(city: "Paris"))
  end

  it "passes anything for an empty schema (tools without params)" do
    expect(described_class.for({}).call({})).to eq(Success({}))
  end
end
```

- [ ] **Step 4: Run to verify failure, then implement**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/contracts/action_contract_spec.rb`
Expected: FAIL — uninitialized constant

```ruby
# frozen_string_literal: true

module ReAct
  module Application
    module Contracts
      # dry-validation of LLM-produced tool arguments (spec §11.2, design
      # §4.3). Built per tool from the Phase 3 schema convention:
      #   {name => {type: :string|:integer|:number|:boolean, description:, required:}}
      # Invalid args are feedback (Failure[:tool_error, …] → error
      # observation), never exceptions (spec §6.3).
      class ActionContract
        include Dry::Monads[:result]

        TYPE_SPECS = {string: :string, integer: :integer, number: :float, boolean: :bool}.freeze

        def self.for(schema)
          return new(nil) if schema.empty?

          contract_class = Dry::Validation.Contract do
            params do
              schema.each do |name, spec|
                type = TYPE_SPECS.fetch(spec.fetch(:type, :string), :string)
                spec[:required] ? required(name).filled(type) : optional(name).maybe(type)
              end
            end
          end

          new(contract_class.new)
        end

        def initialize(contract)
          @contract = contract
        end

        def call(args)
          return Success(args.to_h.transform_keys(&:to_sym)) if @contract.nil?

          result = @contract.call(args.to_h)
          return Success(result.to_h) if result.success?

          Failure[:tool_error, "invalid arguments: #{result.errors.to_h}"]
        end
      end
    end
  end
end
```

Note: inside the `Dry::Validation.Contract do … end` block, `schema` and `TYPE_SPECS` are captured from the enclosing scope — if the DSL's `instance_eval` shadows them, assign locals before the block (`entries = schema; types = TYPE_SPECS`) and use those.

- [ ] **Step 5: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/application/contracts/action_contract_spec.rb`
Expected: PASS

- [ ] **Step 6: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/application/contracts spec/domains/re_act/application/contracts Gemfile
rtk git add Gemfile Gemfile.lock app/domains/re_act/services/application/contracts spec/domains/re_act/application/contracts
rtk git commit -m "✨ ReAct Phase 3b: ActionContract via dry-validation (spec §11.2)"
```

---

### Task 8: `SuspendingGate` + container `gate` key

**Files:**
- Create: `app/domains/re_act/services/infrastructure/gates/suspending_gate.rb`
- Modify: `app/domains/re_act/services/container.rb`, `spec/domains/re_act/container_spec.rb`
- Test: `spec/domains/re_act/infrastructure/suspending_gate_spec.rb`

**Interfaces:**
- Produces: `ReAct::Infrastructure::Gates::SuspendingGate#decision(action:, tool:, policy:)` → `:proceed | :suspend` (pure). Registered as `Container[:gate]`.

- [ ] **Step 1: Write the failing truth-table spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Gates::SuspendingGate do
  subject(:gate) { described_class.new }

  let(:action) { ReAct::Domain::Steps::Action.new(tool_name: "archive") }

  def tool(confirmable)
    Class.new(ReAct::Domain::Ports::Tool) do
      define_method(:confirmable?) { confirmable }
    end.new
  end

  def policy(mode) = ReAct::Domain::Policy.new(confirmation_mode: mode)

  # {[mode, confirmable?] => decision} — spec §9.2 / design §4.5
  {
    [:never, true] => :proceed,
    [:never, false] => :proceed,
    [:confirmable_tools, true] => :suspend,
    [:confirmable_tools, false] => :proceed,
    [:all_actions, true] => :suspend,
    [:all_actions, false] => :suspend
  }.each do |(mode, confirmable), expected|
    it "decides #{expected} for mode=#{mode} confirmable=#{confirmable}" do
      expect(gate.decision(action:, tool: tool(confirmable), policy: policy(mode))).to eq(expected)
    end
  end
end
```

- [ ] **Step 2: Run to verify failure, then implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Gates
      # The default ConfirmationGate (spec §9.2): suspend-and-park. Pure —
      # the adapter acts on the decision; this object only decides.
      class SuspendingGate < Domain::Ports::ConfirmationGate
        def decision(action:, tool:, policy:) # rubocop:disable Lint/UnusedMethodArgument
          case policy.confirmation_mode
          when :never then :proceed
          when :all_actions then :suspend
          else tool.confirmable? ? :suspend : :proceed
          end
        end
      end
    end
  end
end
```

- [ ] **Step 3: Register + update container spec**

Container: replace the `gate` placeholder with `register(:gate) { Infrastructure::Gates::SuspendingGate.new }`. In `container_spec.rb` remove `gate` from the placeholder list and add:

```ruby
  it "resolves the gate to the SuspendingGate" do
    expect(described_class.resolve(:gate)).to be_a(ReAct::Infrastructure::Gates::SuspendingGate)
  end
```

- [ ] **Step 4: Run**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/suspending_gate_spec.rb spec/domains/re_act/container_spec.rb`
Expected: PASS

- [ ] **Step 5: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/infrastructure/gates spec/domains/re_act/infrastructure/suspending_gate_spec.rb
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct Phase 3b: SuspendingGate wired as the gate key (spec §9.2)"
```

---

### Task 9: `RedisFenceSignal` + container `signal_factory` key

**Files:**
- Create: `app/domains/re_act/services/infrastructure/signals/redis_fence_signal.rb`
- Modify: `app/domains/re_act/services/container.rb`, `spec/domains/re_act/container_spec.rb`
- Test: `spec/domains/re_act/infrastructure/redis_fence_signal_spec.rb`

**Interfaces:**
- Produces: `ReAct::Infrastructure::Signals::RedisFenceSignal.new(root_chat_id:, run_at:)` — `#acquire` → `Success() | Failure[:interrupted, "superseded"]` (must match `EnvelopeBuilder::SUPERSEDED_MESSAGE`, exactly like `AtomicSignal`); `#status` → `:run | :pause | :halt | :superseded`. Class methods `signal!(root_chat_id, :pause | :halt)` and `clear!(root_chat_id)` for host intent. Registered as `Container[:signal_factory]` (`RunAgent` calls `signal_factory.call(root_chat_id:, run_at:)`).
- Keys: `re_act:chat:<root_chat_id>:run_at`, `re_act:chat:<root_chat_id>:signal` (spec §8.2 — root-scoped).

- [ ] **Step 1: Write the failing spec** (real Redis; same connection convention as `config/initializers/redis_objects.rb`)

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Signals::RedisFenceSignal do
  include Dry::Monads[:result]

  let(:root_chat_id) { 987_654 }

  after { described_class.clear!(root_chat_id) }

  def signal(run_at) = described_class.new(root_chat_id:, run_at:)

  describe "#acquire (CAS — spec §8.2 rule 1)" do
    it "wins on an empty fence" do
      expect(signal(2.0).acquire).to eq(Success())
    end

    it "wins on an equal token (retry keeps its original run_at)" do
      signal(2.0).acquire
      expect(signal(2.0).acquire).to eq(Success())
    end

    it "loses to a newer cached token" do
      signal(3.0).acquire
      expect(signal(2.0).acquire).to eq(Failure[:interrupted, "superseded"])
    end

    it "newer token overwrites an older one" do
      signal(2.0).acquire
      expect(signal(3.0).acquire).to eq(Success())
      expect(signal(2.0).status).to eq(:superseded)
    end
  end

  describe "#status (one MGET — spec §8.2 checkpoint ①)" do
    it "is :run with no fence writes and no intent" do
      expect(signal(2.0).status).to eq(:run)
    end

    it "is :superseded when the cache holds a later run_at" do
      signal(5.0).acquire
      expect(signal(2.0).status).to eq(:superseded)
    end

    it "reflects host intent — pause then halt" do
      mine = signal(2.0)
      mine.acquire
      described_class.signal!(root_chat_id, :pause)
      expect(mine.status).to eq(:pause)
      described_class.signal!(root_chat_id, :halt)
      expect(mine.status).to eq(:halt)
    end

    it "supersession beats intent" do
      mine = signal(2.0)
      mine.acquire
      described_class.signal!(root_chat_id, :pause)
      signal(9.0).acquire
      expect(mine.status).to eq(:superseded)
    end
  end
end
```

- [ ] **Step 2: Run to verify failure, then implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Signals
      # The run_at fence + user-intent signal over Redis (spec §8.2). The
      # fence handles TAKEOVER (newest run_at wins); the signal handles USER
      # INTENT (pause/halt); one MGET per loop iteration reads both.
      # Key cleanup on terminal states is the Phase 4 sweeper's job.
      class RedisFenceSignal < Domain::Ports::InterruptSignal
        include Dry::Monads[:result]

        SUPERSEDED_MESSAGE = "superseded"

        # Write my run_at only if >= cached (spec §8.2 rule 1) — atomic, so
        # concurrent job starts cannot interleave read-modify-write.
        ACQUIRE_LUA = <<~LUA
          local current = redis.call('GET', KEYS[1])
          if current and tonumber(current) > tonumber(ARGV[1]) then return 0 end
          redis.call('SET', KEYS[1], ARGV[1])
          return 1
        LUA

        class << self
          attr_writer :redis

          def redis
            @redis ||= Redis.new(url: ENV.fetch("REDIS_URL") { Rails.application.credentials.redis.objects_url! })
          end

          def signal!(root_chat_id, intent)
            redis.set(signal_key(root_chat_id), intent.to_s)
          end

          def clear!(root_chat_id)
            redis.del(run_at_key(root_chat_id), signal_key(root_chat_id))
          end

          def run_at_key(root_chat_id) = "re_act:chat:#{root_chat_id}:run_at"
          def signal_key(root_chat_id) = "re_act:chat:#{root_chat_id}:signal"
        end

        attr_reader :root_chat_id, :run_at

        def initialize(root_chat_id:, run_at:)
          super()
          @root_chat_id = root_chat_id
          @run_at = run_at.to_f
        end

        def acquire
          won = redis.eval(ACQUIRE_LUA, keys: [self.class.run_at_key(root_chat_id)], argv: [run_at]) == 1
          won ? Success() : Failure[:interrupted, SUPERSEDED_MESSAGE]
        end

        def status
          cached, intent = redis.mget(self.class.run_at_key(root_chat_id), self.class.signal_key(root_chat_id))
          return :superseded if cached && cached.to_f > run_at

          case intent
          when "halt" then :halt
          when "pause" then :pause
          else :run
          end
        end

        private

        def redis = self.class.redis
      end
    end
  end
end
```

- [ ] **Step 3: Register + update container spec**

Container: `register(:signal_factory) { Infrastructure::Signals::RedisFenceSignal.method(:new) }`. Container spec: remove `signal_factory` from placeholders; add:

```ruby
  it "resolves signal_factory to a RedisFenceSignal builder" do
    signal = described_class.resolve(:signal_factory).call(root_chat_id: 1, run_at: 1.0)
    expect(signal).to be_a(ReAct::Infrastructure::Signals::RedisFenceSignal)
  end
```

- [ ] **Step 4: Run**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/redis_fence_signal_spec.rb spec/domains/re_act/container_spec.rb`
Expected: PASS (needs a reachable Redis — same requirement redis-objects already imposes on the suite).

- [ ] **Step 5: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/infrastructure/signals spec/domains/re_act/infrastructure/redis_fence_signal_spec.rb
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct Phase 3b: RedisFenceSignal — Lua CAS fence + intent key (spec §8.2)"
```

---

### Task 10: `RubyLlmToolAdapter` — the halt enforcement point

**Files:**
- Create: `app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb`
- Test: `spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`

**Interfaces:**
- Consumes: `Contracts::ActionContract.for` (Task 7), `Ports::ConfirmationGate#decision` (Task 8 shape), `Domain::FailureBreaker#open_for?`, `TrajectoryProjection.from`, the Phase 3 tool-schema convention.
- Produces: `ReAct::Infrastructure::Tools::RubyLlmToolAdapter.new(port, chat:, policy:, gate:, signal:, breaker:, projection:, on_outcome:)` — a `RubyLLM::Tool` whose `#execute(**args)` runs the §6.2 sequence and **always** returns `halt(…)`. `on_outcome` is a callable receiving `true` (success observation), `false` (error observation), or `nil` (marker — no real execution; the session leaves `tool_success` nil and the projection skips the row).
- Verified gem facts this design rests on: `RubyLLM::Chat#with_tool` accepts instances; `Tool#name/#description/#params_schema` are overridable instance methods; `Tool#call` skips keyword validation when `execute` takes `**args`; `halt(content)` stops auto-continuation but the gem still persists the `:tool` message.

- [ ] **Step 1: Write the failing spec** (stub port + real domain objects; no LLM, no DB beyond the chat rows)

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Tools::RubyLlmToolAdapter do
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
      def initialize = @calls = []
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

  def adapter(the_port = port, the_signal: signal)
    described_class.new(
      the_port,
      chat:, policy:, gate:, signal: the_signal,
      breaker: ReAct::Domain::FailureBreaker.new,
      projection: ReAct::Infrastructure::Persistence::TrajectoryProjection,
      on_outcome: ->(outcome) { outcomes << outcome }
    )
  end

  it "satisfies the RubyLLM tool surface from the port" do
    expect(adapter.name).to eq("lookup")
    expect(adapter.description).to eq("Looks things up")
    expect(adapter.params_schema).to eq(
      "type" => "object",
      "properties" => {"city" => {"type" => "string", "description" => "City"}},
      "required" => ["city"],
      "additionalProperties" => false, "strict" => true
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
  end

  it "halts a Failure from the port as an error observation (outcome false)" do
    failing = Class.new(port_class) do
      def call(context:, **args) = Failure[:tool_error, "no rows matched"]
    end.new
    result = adapter(failing).execute(city: "Nowhere")
    expect(result.content).to eq("no rows matched")
    expect(outcomes).to eq([false])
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
    result = adapter(confirmable).execute(city: "Paris")
    expect(chat.reload.status).to eq("awaiting_confirmation")
    expect(result.content).to include("awaiting confirmation")
    expect(confirmable.calls).to be_empty
    expect(outcomes).to eq([nil])
  end

  it "halts with the breaker message once the tool's failures reach the threshold" do
    # Interleave action/observation pairs — two simultaneously-pending
    # Actions would trip the §4.3 invariants inside the projection.
    2.times do |i|
      message = chat.messages.create!(role: "assistant", content: "try #{i}")
      tool_call = message.tool_calls.create!(tool_call_id: "f#{i}", name: "lookup", arguments: {})
      chat.messages.create!(role: "tool", content: "err", parent_tool_call: tool_call, tool_success: false)
    end
    result = adapter.execute(city: "Paris")
    expect(result.content).to include("disabled after repeated failures")
    expect(port.calls).to be_empty
    expect(outcomes).to eq([false])
  end

  it "halts invalid args as an error observation without running the port" do
    result = adapter.execute(limit: 3)
    expect(result.content).to include("invalid arguments")
    expect(port.calls).to be_empty
    expect(outcomes).to eq([false])
  end

  it "halts a timeout as an error observation" do
    slow = Class.new(port_class) do
      def call(context:, **args)
        sleep 2
        Success("late")
      end
    end.new
    result = adapter(slow).execute(city: "Paris")
    expect(result.content).to include("timed out")
    expect(outcomes).to eq([false])
  end

  it "stands down without executing when the fence is superseded (nil marker)" do
    fence = ReAct::Application::Signals::AtomicSignal::Fence.new
    mine = ReAct::Application::Signals::AtomicSignal.new(run_at: 1.0, fence:)
    ReAct::Application::Signals::AtomicSignal.new(run_at: 2.0, fence:).acquire
    result = adapter(the_signal: mine).execute(city: "Paris")
    expect(result.content).to include("superseded")
    expect(port.calls).to be_empty
    expect(outcomes).to eq([nil])
  end
end
```

- [ ] **Step 2: Run to verify failure, then implement**

```ruby
# frozen_string_literal: true

require "timeout"

module ReAct
  module Infrastructure
    module Tools
      # One heartbeat's enforcement point (spec §6.2, design §4.2). Wraps a
      # Ports::Tool as a RubyLLM::Tool. Every branch returns halt(...) so
      # control always returns to RunAgent's checkpoints. Outcome protocol
      # (consumed by ActsAsChatSession's tool_success stamping): true =
      # success observation, false = error observation, nil = marker (no
      # real execution — projection skips the persisted tool row).
      class RubyLlmToolAdapter < RubyLLM::Tool
        include Dry::Monads[:result]

        def initialize(port, chat:, policy:, gate:, signal:, breaker:, projection:, on_outcome:)
          super()
          @port = port
          @chat = chat
          @policy = policy
          @gate = gate
          @signal = signal
          @breaker = breaker
          @projection = projection
          @on_outcome = on_outcome
        end

        def name = @port.name

        def description = @port.description

        def params_schema
          @params_schema ||= build_params_schema
        end

        def execute(**args)
          return marker_halt("superseded — standing down") if @signal.status == :superseded
          return failure_halt("not authorized for tool '#{name}'") unless @port.allowed?(tool_context)
          return suspend_halt if suspend?(args)
          if breaker_open?
            return failure_halt("tool '#{name}' disabled after repeated failures — use another approach")
          end

          run_validated(args)
        end

        private

        def tool_context
          Domain::Ports::ToolContext.new(
            chat: @chat, user: @chat.account, agent_name: @chat.agent.to_s, depth: @chat.depth
          )
        end

        def suspend?(args)
          action = Domain::Steps::Action.new(tool_name: name, arguments: args)
          @gate.decision(action:, tool: @port, policy: @policy) == :suspend
        end

        # Nothing executes; the chat parks. ruby_llm still persists the halt
        # content as a :tool message — the nil outcome leaves tool_success
        # unstamped so the projection skips that marker row (design §3.4).
        def suspend_halt
          @chat.awaiting_confirmation!
          marker_halt("awaiting confirmation for tool '#{name}'")
        end

        def breaker_open?
          @breaker.open_for?(name, @projection.from(@chat), @policy)
        end

        def run_validated(args)
          case contract.call(args)
          in Success(clean) then run_port(clean)
          in Failure[_, message] then failure_halt(message)
          end
        end

        def run_port(args)
          result = Timeout.timeout(@policy.step_timeout) { @port.call(context: tool_context, **args) }
          case result
          in Success(payload) then success_halt(payload)
          in Failure[_, message] then failure_halt(message.to_s)
          end
        rescue Timeout::Error
          failure_halt("tool '#{name}' timed out after #{@policy.step_timeout}s")
        end

        def contract
          @contract ||= Application::Contracts::ActionContract.for(@port.schema)
        end

        def build_params_schema
          properties = @port.schema.to_h do |param, spec|
            [param.to_s, {"type" => spec.fetch(:type, :string).to_s, "description" => spec[:description]}.compact]
          end
          required = @port.schema.select { |_, spec| spec[:required] }.keys.map(&:to_s)
          {"type" => "object", "properties" => properties, "required" => required,
           "additionalProperties" => false, "strict" => true}
        end

        def success_halt(payload)
          @on_outcome.call(true)
          halt(payload.is_a?(String) ? payload : payload.to_json)
        end

        def failure_halt(message)
          @on_outcome.call(false)
          halt(message)
        end

        def marker_halt(message)
          @on_outcome.call(nil)
          halt(message)
        end
      end
    end
  end
end
```

- [ ] **Step 3: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb`
Expected: PASS

- [ ] **Step 4: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/infrastructure/tools spec/domains/re_act/infrastructure/ruby_llm_tool_adapter_spec.rb
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct Phase 3b: RubyLlmToolAdapter — §6.2 checkpoint sequence behind halt"
```

---

### Task 11: `ActsAsChatSession` + container `session_factory` key

**Files:**
- Create: `app/domains/re_act/services/infrastructure/llm/acts_as_chat_session.rb`
- Modify: `app/domains/re_act/services/container.rb`, `spec/domains/re_act/container_spec.rb`
- Test: `spec/domains/re_act/infrastructure/acts_as_chat_session_spec.rb`

**Interfaces:**
- Consumes: `RubyLlmToolAdapter` (Task 10, incl. the outcome protocol), `Application::Prompt.system_for(config)`.
- Produces: `ReAct::Infrastructure::LLM::ActsAsChatSession` implementing `Ports::ChatSession` — `#first_or_continue` (`chat.ask(chat.goal)` when no user message yet, else `chat.complete`), `#continue` (`chat.complete`), both → `Success() | Failure[:llm_error, message]`. `ActsAsChatSession.factory` → the lambda registered as `Container[:session_factory]`, called by `RunAgent` as `session_factory.call(chat, config:, gate:, signal:)`.
- Stamping (design §4.2 step 7): the AR-level `on_end_message` **chains** after the gem's persistence callback (verified in `chat_methods.rb`), so when our block sees a `:tool` message the row is already persisted; we pair it with the adapter's queued outcome and `update_column(:tool_success, …)`. Empty queue means the gem's own unknown-tool error path persisted a tool row our adapter never saw ⇒ stamp `false` (it *is* a failed observation, spec §6.3).

- [ ] **Step 1: Write the failing spec** (stub the LLM boundary — `chat.ask`/`chat.complete`; no network)

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::LLM::ActsAsChatSession do
  include Dry::Monads[:result]

  let(:account) { create(:account) }
  let(:chat) { ReAct::Chat.create!(account:, goal: "find the code", status: :pending, agent: "DemoAgent") }
  let(:gate) { ReAct::Infrastructure::Gates::SuspendingGate.new }
  let(:signal) { ReAct::Application::Signals::AtomicSignal.new(run_at: 1.0) }
  let(:config) do
    ReAct::Domain::AgentConfig.new(
      name: "demo", description: "d", model: "mistral-small-latest",
      role_prompt: "You are a test agent.",
      elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET
    )
  end

  subject(:session) { described_class.new(chat:, config:, gate:, signal:) }

  describe "#first_or_continue" do
    it "asks with the goal on a fresh chat" do
      expect(chat).to receive(:ask).with("find the code")
      expect(session.first_or_continue).to eq(Success())
    end

    it "completes when a user message already exists (resume — spike assert 2)" do
      chat.messages.create!(role: "user", content: "find the code")
      expect(chat).to receive(:complete)
      expect(chat).not_to receive(:ask)
      expect(session.first_or_continue).to eq(Success())
    end
  end

  describe "#continue" do
    it "delegates to chat.complete" do
      expect(chat).to receive(:complete)
      expect(session.continue).to eq(Success())
    end

    it "maps RubyLLM errors to Failure[:llm_error] at this boundary only" do
      allow(chat).to receive(:complete).and_raise(RubyLLM::Error.allocate)
      result = session.continue
      expect(result).to be_failure
      expect(result.failure.first).to eq(:llm_error)
    end
  end

  describe "wiring" do
    it "persists the five-slot system prompt once on a fresh chat" do
      session
      system_messages = chat.messages.where(role: "system")
      expect(system_messages.count).to eq(1)
      expect(system_messages.first.content).to include("ROLE", "REASONING", "ELICITATION POLICY", "OUTPUT")
    end

    it "does not duplicate the system prompt on re-instantiation (resume)" do
      described_class.new(chat:, config:, gate:, signal:)
      described_class.new(chat: chat.reload, config:, gate:, signal:)
      expect(chat.messages.where(role: "system").count).to eq(1)
    end
  end

  describe "tool_success stamping (outcome protocol)" do
    def persist_tool_row
      message = chat.messages.create!(role: "assistant", content: "calling")
      tool_call = message.tool_calls.create!(tool_call_id: SecureRandom.hex(4), name: "lookup", arguments: {})
      chat.messages.create!(role: "tool", content: "result", parent_tool_call: tool_call)
    end

    it "stamps true for a queued success outcome" do
      session.send(:record_outcome, true)
      row = persist_tool_row
      session.send(:stamp_tool_success, instance_double(RubyLLM::Message, role: :tool))
      expect(row.reload.tool_success).to be(true)
    end

    it "leaves the marker row unstamped for a nil outcome (gate suspension)" do
      session.send(:record_outcome, nil)
      row = persist_tool_row
      session.send(:stamp_tool_success, instance_double(RubyLLM::Message, role: :tool))
      expect(row.reload.tool_success).to be_nil
    end

    it "stamps false when the queue is empty (gem-level unknown-tool error)" do
      row = persist_tool_row
      session.send(:stamp_tool_success, instance_double(RubyLLM::Message, role: :tool))
      expect(row.reload.tool_success).to be(false)
    end

    it "ignores non-tool messages" do
      session.send(:record_outcome, true)
      session.send(:stamp_tool_success, instance_double(RubyLLM::Message, role: :assistant))
      expect(chat.messages.where(role: "tool").where.not(tool_success: nil)).to be_empty
    end
  end
end
```

Note: `RubyLLM::Error.allocate` sidesteps the error's constructor (it expects an HTTP response). If `instance_double(RubyLLM::Message, role: :tool)` fights the verified-double (role signature), fall back to `double(role: :tool)`.

- [ ] **Step 2: Run to verify failure, then implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Infrastructure
    module LLM
      # Ports::ChatSession over an acts_as_chat record (spec §6.2, design
      # §4.1). Construction wires the system prompt (once), the halt
      # adapters, and the tool_success stamping callback. RubyLLM errors
      # become Failure[:llm_error] here and nowhere else.
      class ActsAsChatSession < Domain::Ports::ChatSession
        include Dry::Monads[:result]

        def self.factory
          lambda do |chat, config:, gate:, signal:|
            new(chat:, config:, gate:, signal:)
          end
        end

        def initialize(chat:, config:, gate:, signal:,
          breaker: Domain::FailureBreaker.new,
          projection: Persistence::TrajectoryProjection)
          super()
          @chat = chat
          @config = config
          @gate = gate
          @signal = signal
          @breaker = breaker
          @projection = projection
          @outcomes = []
          wire!
        end

        def first_or_continue
          fresh? ? guard { @chat.ask(@chat.goal) } : continue
        end

        def continue
          guard { @chat.complete }
        end

        private

        def fresh?
          @chat.messages.where(role: "user").none?
        end

        def guard
          yield
          Success()
        rescue RubyLLM::Error => e
          Failure[:llm_error, e.message.to_s]
        end

        def wire!
          @chat.with_instructions(Application::Prompt.system_for(@config)) if needs_instructions?
          @chat.with_tools(*adapters, replace: true)
          @chat.on_end_message { |message| stamp_tool_success(message) }
        end

        def needs_instructions?
          @chat.messages.where(role: "system").none?
        end

        def adapters
          @config.tools.map do |port|
            Tools::RubyLlmToolAdapter.new(
              port,
              chat: @chat, policy: @config.policy, gate: @gate, signal: @signal,
              breaker: @breaker, projection: @projection,
              on_outcome: method(:record_outcome)
            )
          end
        end

        def record_outcome(outcome)
          @outcomes << outcome
        end

        # Runs on the AR-level on_end_message, which CHAINS after the gem's
        # persistence callback — the :tool row is already persisted here.
        # Outcomes queue in execution order; tool rows persist in the same
        # order. Empty queue = the gem's unknown-tool error path persisted a
        # row our adapter never saw — that IS a failed observation (§6.3).
        def stamp_tool_success(message)
          return unless message&.role.to_s == "tool"

          outcome = @outcomes.empty? ? false : @outcomes.shift
          return if outcome.nil?

          @chat.messages.where(role: "tool").order(:id).last&.update_column(:tool_success, outcome)
        end
      end
    end
  end
end
```

- [ ] **Step 3: Register + update container spec**

Container: `register(:session_factory) { Infrastructure::LLM::ActsAsChatSession.factory }`. Container spec: remove `session_factory` from placeholders; add:

```ruby
  it "resolves session_factory to the ActsAsChatSession builder" do
    expect(described_class.resolve(:session_factory)).to respond_to(:call)
  end
```

- [ ] **Step 4: Run**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/infrastructure/acts_as_chat_session_spec.rb spec/domains/re_act/container_spec.rb`
Expected: PASS

- [ ] **Step 5: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services/infrastructure/llm spec/domains/re_act/infrastructure/acts_as_chat_session_spec.rb
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct Phase 3b: ActsAsChatSession — halt adapters + tool_success stamping (design §4.1)"
```

---

### Task 12: Demo tools + `DemoAgent` (spec support) + tool-port LSP contract

**Files:**
- Create: `spec/support/re_act_demo.rb`
- Test: `spec/domains/re_act/demo_tools_spec.rb`

**Interfaces:**
- Produces (consumed by resolver/facade/job/smoke specs): `ReActDemo::LookupTool` (read-only; canned data; `Failure[:tool_error, …]` on unknown city), `ReActDemo::ArchiveTool` (`confirmable? = true`; records invocations on **class-level** `ArchiveTool.invocations`, `ArchiveTool.reset!` — class-level because the resolver builds fresh config instances), `ReActDemo::DemoAgent.config` → memoized `AgentConfig` (the Phase 3 resolver convention).

- [ ] **Step 1: Write the support file**

```ruby
# frozen_string_literal: true

# Neutral demo tools + agent for ReAct Phase 3 (design §5). Spec support
# only — deliberately not coupled to any care_connect domain logic.
module ReActDemo
  class LookupTool < ReAct::Domain::Ports::Tool
    include Dry::Monads[:result]

    CODES = {"paris" => "ZX-99", "berlin" => "AQ-12"}.freeze

    def name = "lookup"
    def description = "Looks up the internal code for a city. Use whenever asked for a city code."
    def schema = {city: {type: :string, description: "City name", required: true}}.freeze

    def call(context:, **args)
      code = CODES[args[:city].to_s.downcase]
      return Failure[:tool_error, "no rows matched city '#{args[:city]}'"] unless code

      Success("code for #{args[:city]} is #{code}")
    end
  end

  class ArchiveTool < ReAct::Domain::Ports::Tool
    include Dry::Monads[:result]

    class << self
      def invocations = @invocations ||= []
      def reset! = invocations.clear
    end

    def name = "archive_city"
    def description = "Archives a city record. Irreversible — use only when explicitly asked to archive."
    def schema = {city: {type: :string, description: "City name", required: true}}.freeze
    def confirmable? = true

    def call(context:, **args)
      self.class.invocations << args
      Success("archived #{args[:city]}")
    end
  end

  # Satisfies the Phase 3 resolver convention (design §4.6): a class-name
  # string in chats.agent, constantized, answering .config with an AgentConfig.
  class DemoAgent
    def self.config
      @config ||= ReAct::Domain::AgentConfig.new(
        name: "demo",
        description: "Demo agent for ReAct Phase 3 integration tests",
        model: "mistral-small-latest",
        role_prompt: "You are a city-records assistant. Use your tools to look up or archive city records.",
        elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
        tools: [LookupTool.new, ArchiveTool.new],
        policy: ReAct::Domain::Policy.new(max_steps: 6)
      )
    end
  end
end
```

- [ ] **Step 2: Write the spec — shared LSP contract + behavior**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "ReActDemo tools" do
  include Dry::Monads[:result]

  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "demo", depth: 0)
  end

  describe ReActDemo::LookupTool do
    let(:tool) { described_class.new }

    it_behaves_like "a ReAct tool port"

    it "returns canned data for a known city" do
      expect(tool.call(context: tool_context, city: "Paris")).to eq(Success("code for Paris is ZX-99"))
    end

    it "returns informative feedback for an unknown city (spec §4.2 corollary)" do
      result = tool.call(context: tool_context, city: "Atlantis")
      expect(result).to eq(Failure[:tool_error, "no rows matched city 'Atlantis'"])
    end

    it "is not confirmable" do
      expect(tool.confirmable?).to be(false)
    end
  end

  describe ReActDemo::ArchiveTool do
    let(:tool) { described_class.new }

    before { described_class.reset! }

    it_behaves_like "a ReAct tool port"

    it "is confirmable" do
      expect(tool.confirmable?).to be(true)
    end

    it "records invocations at class level" do
      tool.call(context: tool_context, city: "Berlin")
      expect(described_class.invocations).to eq([{city: "Berlin"}])
    end
  end

  describe ReActDemo::DemoAgent do
    it "answers .config with a valid AgentConfig (resolver convention)" do
      config = described_class.config
      expect(config).to be_a(ReAct::Domain::AgentConfig)
      expect(config.model).to eq("mistral-small-latest")
      expect(config.tools.map(&:name)).to contain_exactly("lookup", "archive_city")
    end
  end
end
```

- [ ] **Step 3: Run**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/demo_tools_spec.rb`
Expected: PASS (support files autoload via the existing `spec/support` glob in `rails_helper`)

- [ ] **Step 4: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop spec/support/re_act_demo.rb spec/domains/re_act/demo_tools_spec.rb
rtk git add spec/support/re_act_demo.rb spec/domains/re_act/demo_tools_spec.rb
rtk git commit -m "🧪 ReAct Phase 3b: neutral demo tools + DemoAgent under the tool-port LSP contract"
```

---

### Task 13: `Agents::Resolver` + container `registry` key

**Files:**
- Create: `app/domains/re_act/services/agents/resolver.rb`
- Modify: `app/domains/re_act/services/container.rb`, `spec/domains/re_act/container_spec.rb`
- Test: `spec/domains/re_act/agents/resolver_spec.rb`

**Interfaces:**
- Produces: `ReAct::Agents::Resolver#agent_config_for(chat)` → `chat.agent.constantize.config` (an `AgentConfig`). Registered as `Container[:registry]`. Unknown class names raise `NameError`; classes without `.config` raise `NoMethodError` — a mis-tagged chat is a bug, not feedback (design §4.6).

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Agents::Resolver do
  subject(:resolver) { described_class.new }

  let(:account) { create(:account) }

  def chat_for(agent) = ReAct::Chat.create!(account:, goal: "g", status: :pending, agent:)

  it "resolves the chat's agent class name to its config" do
    config = resolver.agent_config_for(chat_for("ReActDemo::DemoAgent"))
    expect(config).to be(ReActDemo::DemoAgent.config)
  end

  it "raises NameError for an unknown class name (mis-tagged chat = bug)" do
    expect { resolver.agent_config_for(chat_for("NoSuchAgent")) }.to raise_error(NameError)
  end

  it "raises NoMethodError for a class without .config" do
    expect { resolver.agent_config_for(chat_for("String")) }.to raise_error(NoMethodError)
  end
end
```

- [ ] **Step 2: Run to verify failure, then implement**

```ruby
# frozen_string_literal: true

module ReAct
  module Agents
    # The minimal Phase 3 registry (design §4.6): chats.agent stores an
    # actual class name; the class answers .config with an AgentConfig.
    # Phase 4's definitions DSL builds on this same convention. Failures
    # here raise — a mis-tagged chat is a bug, not model feedback.
    class Resolver
      def agent_config_for(chat)
        chat.agent.constantize.config
      end
    end
  end
end
```

- [ ] **Step 3: Register + finalize container spec**

Container: `register(:registry) { Agents::Resolver.new }` — this was the last placeholder; the final container reads:

```ruby
# frozen_string_literal: true

module ReAct
  # Wiring (spec §3): application depends on ports; adapters register here.
  # Blocks are resolved per-request (no memoization); every key is
  # overridable with `stub` in specs.
  class Container
    extend Dry::Container::Mixin

    register(:breaker) { Domain::FailureBreaker.new }
    register(:registry) { Agents::Resolver.new }
    register(:gate) { Infrastructure::Gates::SuspendingGate.new }
    register(:session_factory) { Infrastructure::LLM::ActsAsChatSession.factory }
    register(:signal_factory) { Infrastructure::Signals::RedisFenceSignal.method(:new) }
    register(:projection) { Infrastructure::Persistence::TrajectoryProjection }
  end
end
```

Container spec: delete the placeholder loop entirely; add `it "resolves the registry to the class-name Resolver"` asserting `be_a(ReAct::Agents::Resolver)`.

- [ ] **Step 4: Run**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/resolver_spec.rb spec/domains/re_act/container_spec.rb spec/domains/re_act/application/run_agent_spec.rb`
Expected: PASS — RunAgent specs override every key via constructor, so real registrations don't disturb them.

- [ ] **Step 5: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/services spec/domains/re_act
rtk git add app/domains/re_act spec/domains/re_act
rtk git commit -m "✨ ReAct Phase 3b: class-name Resolver — all five container keys now real (design §4.6)"
```

---

### Task 14: Facade — `ReAct.run` / `ReAct.spawn`

**Files:**
- Modify: `app/domains/re_act/re_act.rb`
- Test: `spec/domains/re_act/facade_spec.rb`

**Interfaces:**
- Produces:
  - `ReAct.run(chat:, run_at:, decision: nil)` → the §10.1 envelope **hash** (`RunAgent` → `EnvelopeBuilder#call(result, chat_id:, final_answer:)` → `AgentResult#to_h`). `final_answer` is the projected trajectory's `final_answer&.text`, computed only for `Success(Completed)`.
  - `ReAct.spawn(agent_class, goal:, account:)` → persisted root `ReAct::Chat` (`agent:` class name, `status: :pending`, `depth: 0`) with its model set from the agent's config via `chat.with_model(config.model)` (the gem resolves the provider from its registry and `find_or_create_by!`s the `ReAct::AIModel` row — verified in `chat_methods.rb#resolve_model_from_strings`).

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct do
  include Dry::Monads[:result]

  let(:account) { create(:account) }

  describe ".spawn" do
    it "creates a pending root chat carrying agent class name, goal, owner, and model" do
      chat = described_class.spawn(ReActDemo::DemoAgent, goal: "find the code for Paris", account:)

      expect(chat).to be_a(ReAct::Chat)
      expect(chat).to be_persisted
      expect(chat.agent).to eq("ReActDemo::DemoAgent")
      expect(chat.goal).to eq("find the code for Paris")
      expect(chat.account).to eq(account)
      expect(chat.status).to eq("pending")
      expect(chat.depth).to eq(0)
      expect(chat.ai_model.model_id).to eq("mistral-small-latest")
    end
  end

  describe ".run" do
    let(:chat) { described_class.spawn(ReActDemo::DemoAgent, goal: "g", account:) }

    it "returns the envelope hash from a RunAgent result" do
      outcome = Success(ReAct::Domain::RunOutcome::Completed.new(chat_id: chat.id))
      run_agent = instance_double(ReAct::Application::RunAgent, call: outcome)
      allow(ReAct::Application::RunAgent).to receive(:new).and_return(run_agent)
      chat.messages.create!(role: "assistant", content: "The code is ZX-99.")

      envelope = described_class.run(chat:, run_at: 1.0)

      expect(run_agent).to have_received(:call).with(chat:, run_at: 1.0, decision: nil)
      expect(envelope).to include(status: :completed, message: "The code is ZX-99.", chat_id: chat.id)
    end

    it "refuses a closed chat with the :closed envelope and no state writes" do
      chat.update!(status: :closed)
      envelope = described_class.run(chat:, run_at: 1.0)
      expect(envelope[:status]).to eq(:closed)
      expect(chat.reload.status).to eq("closed")
    end
  end
end
```

- [ ] **Step 2: Run to verify failure, then implement**

Replace `app/domains/re_act/re_act.rb` with:

```ruby
# frozen_string_literal: true

# Facade (spec §3): the host integrates at the job boundary (§8) and this
# envelope contract (§10). ReAct.compose arrives with Phase 4's AgentTool.
module ReAct
  class << self
    # → the §10.1 envelope hash.
    def run(chat:, run_at:, decision: nil)
      result = Application::RunAgent.new.call(chat:, run_at:, decision:)
      Application::EnvelopeBuilder.new.call(
        result,
        chat_id: chat.root.id,
        final_answer: final_answer_for(result, chat)
      ).to_h
    end

    # → a persisted pending root chat for the agent class (design §4.7).
    def spawn(agent_class, goal:, account:)
      config = agent_class.config
      Chat.create!(agent: agent_class.name, goal:, account:, depth: 0, status: :pending)
        .tap { |chat| chat.with_model(config.model) }
    end

    private

    def final_answer_for(result, chat)
      return nil unless result.success? && result.value!.is_a?(Domain::RunOutcome::Completed)

      Container[:projection].from(chat).final_answer&.text
    end
  end
end
```

- [ ] **Step 3: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/facade_spec.rb`
Expected: PASS

- [ ] **Step 4: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/re_act.rb spec/domains/re_act/facade_spec.rb
rtk git add app/domains/re_act/re_act.rb spec/domains/re_act/facade_spec.rb
rtk git commit -m "✨ ReAct Phase 3b: ReAct.run / ReAct.spawn facade (spec §10)"
```

---

### Task 15: `ReAct::AgentRunJob`

**Files:**
- Create: `app/domains/re_act/jobs/agent_run_job.rb`
- Test: `spec/domains/re_act/jobs/agent_run_job_spec.rb`

**Interfaces:**
- Consumes: `ReAct.run` (Task 14), `Account#current_tenant`, `Current.account/organization`, `Organization#switch`.
- Produces: `ReAct::AgentRunJob.perform_later(account_id, chat_id:, run_at:, decision: nil)` — the host's unit of execution (design §4.7, `Assistant::ChatAskJob` idiom). `run_at` is stamped `Time.current.to_f` at **enqueue** time by the caller; `retry_on` re-runs with original args so retries keep their fencing token.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::AgentRunJob do
  let(:account) { create(:account) }
  let(:chat) { ReAct.spawn(ReActDemo::DemoAgent, goal: "g", account:) }
  let(:envelope) { {status: :completed, message: "done", options: [], chat_id: chat.id} }
  let(:captured) { {} }

  before do
    # Capture call-time state INSIDE the stub — the tenant switch and
    # CurrentAttributes unwind once perform_now returns, so have_received
    # blocks (which run at verification time) would see reset state.
    allow(ReAct).to receive(:run) do |**args|
      captured[:args] = args
      captured[:tenant] = Apartment::Tenant.current
      captured[:current_account] = Current.account
      captured[:current_organization] = Current.organization
      envelope
    end
  end

  it "switches tenant, sets Current, and runs the chat with the fence token" do
    described_class.perform_now(account.id, chat_id: chat.id, run_at: 42.5)

    expect(captured[:args]).to eq(chat: chat, run_at: 42.5, decision: nil)
    expect(captured[:tenant]).to eq(account.current_tenant.tenant_name)
    expect(captured[:current_account]).to eq(account)
    expect(captured[:current_organization]).to eq(account.current_tenant)
  end

  it "forwards a decision on resume enqueues" do
    described_class.perform_now(account.id, chat_id: chat.id, run_at: 2.0, decision: "approve")
    expect(captured[:args]).to include(decision: "approve")
  end
end
```

- [ ] **Step 2: Run to verify failure, then implement**

```ruby
# frozen_string_literal: true

module ReAct
  # The unit of execution (spec §8.1, design §4.7) — follows the
  # Assistant::ChatAskJob idiom: account-first tenant resolution, Current
  # attributes, organization.switch. run_at is REQUIRED and stamped
  # Time.current.to_f at ENQUEUE time; retry_on re-executes with the
  # ORIGINAL args, so a retry keeps its fencing token and a newer run
  # supersedes it. Host notification wiring is Phase 5 territory — this job
  # logs the envelope status and stops.
  class AgentRunJob < ApplicationJob
    queue_as :re_act
    retry_on RubyLLM::BadRequestError, wait: :polynomially_longer, attempts: 3

    def perform(account_id, chat_id:, run_at:, decision: nil)
      account              = Account.find(account_id)
      organization         = account.current_tenant
      Current.account      = account
      Current.organization = organization

      organization.switch do
        chat = Chat.find(chat_id)
        set_sentry_context(chat)
        envelope = ReAct.run(chat:, run_at:, decision:)
        Rails.logger.info("[ReAct::AgentRunJob] chat=#{chat.id} status=#{envelope[:status]}")
      end
    end

    private

    def set_sentry_context(chat)
      Sentry.set_tags(
        re_act_chat_id: chat.id,
        account_id: chat.account&.hashid,
        organization: Apartment::Tenant.current
      )
      Sentry.set_user(id: chat.account_id) if chat.account_id
    end
  end
end
```

- [ ] **Step 3: Run to verify pass**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/jobs/agent_run_job_spec.rb`
Expected: PASS

- [ ] **Step 4: RuboCop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/jobs spec/domains/re_act/jobs
rtk git add app/domains/re_act/jobs spec/domains/re_act/jobs
rtk git commit -m "✨ ReAct Phase 3b: AgentRunJob — tenant-aware GoodJob entry point (spec §8.1)"
```

---

### Task 16: VCR smoke test + Phase 3 exit gate

**Files:**
- Create: `spec/domains/re_act/integration/phase3_smoke_spec.rb`
- Create (recorded): `spec/cassettes/re_act_phase_3_smoke/…` (auto-named by VCR from descriptions)

**Interfaces:** consumes everything. This is spec §12 Phase 3's "live smoke test".

- [ ] **Step 1: Write the smoke spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

# Live smoke for ReAct Phase 3 (design §5): the real loop against
# mistral-small-latest through VCR cassettes. Re-record with:
#   RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/phase3_smoke_spec.rb
RSpec.describe "ReAct Phase 3 smoke", :mistral, :vcr do
  let(:account) { create(:account) }

  before { ReActDemo::ArchiveTool.reset! }

  it "completes a lookup run end to end" do
    chat = ReAct.spawn(
      ReActDemo::DemoAgent,
      goal: "What is the internal code for Paris? Use your lookup tool, then answer.",
      account:
    )

    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(envelope[:chat_id]).to eq(chat.id)
    expect(envelope[:message]).to include("ZX-99")
    expect(chat.reload.status).to eq("completed")

    trajectory = ReAct::Infrastructure::Persistence::TrajectoryProjection.from(chat)
    expect(trajectory).to be_finished
    classes = trajectory.steps.map(&:class)
    expect(classes).to include(ReAct::Domain::Steps::Action, ReAct::Domain::Steps::Observation,
      ReAct::Domain::Steps::FinalAnswer)
    expect(chat.messages.where(role: "tool").pluck(:tool_success)).to all(be(true))
  end

  it "parks awaiting_confirmation before the confirmable tool executes" do
    chat = ReAct.spawn(
      ReActDemo::DemoAgent,
      goal: "Archive the city record for Berlin using your archive_city tool.",
      account:
    )

    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:awaiting_confirmation)
    expect(envelope[:chat_id]).to eq(chat.id)
    expect(envelope[:pending_chat_id]).to eq(chat.id)
    expect(envelope[:options].map { |option| option[:value] }).to eq(%w[approve deny])
    expect(chat.reload.status).to eq("awaiting_confirmation")
    expect(ReActDemo::ArchiveTool.invocations).to be_empty
    # The gate's marker row stays unstamped, so the Action is still pending:
    trajectory = ReAct::Infrastructure::Persistence::TrajectoryProjection.from(chat)
    expect(trajectory.steps.last).to be_a(ReAct::Domain::Steps::Action)
  end
end
```

Housekeeping note: `ReAct.run` acquires the real Redis fence keyed on the chat id. Test chat ids vary per run and DatabaseCleaner rolls rows back, but stale fence keys linger in Redis — add an `after { ReAct::Infrastructure::Signals::RedisFenceSignal.clear!(chat.id) }` if key buildup ever matters locally; ids don't repeat within a run, so assertions are unaffected.

- [ ] **Step 2: Record the cassettes (live Mistral call — needs `MISTRAL_API_KEY`)**

Run: `RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec --tag mistral spec/domains/re_act/integration/phase3_smoke_spec.rb`
Expected: 2 examples, 0 failures; new cassette YAML under `spec/cassettes/`. If the model refuses to call the tool (small-model flakiness, design §Phase-0 note), tighten the goal wording or fall back to `mistral-large-latest` in `DemoAgent.config` and re-record.

- [ ] **Step 3: Replay offline to prove determinism**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/phase3_smoke_spec.rb`
Expected: PASS with zero live HTTP (VCR replay).

- [ ] **Step 4: Phase 3 exit gate — everything**

Run: `rtk proxy with-rvm bin/rake` (spec + erb_lint + eslint + stylelint + rubocop)
Expected: green across the board — the design's exit criterion.

- [ ] **Step 5: Refresh the knowledge graph**

Run: `graphify update .`

- [ ] **Step 6: Commit**

```bash
rtk git add spec/domains/re_act/integration spec/cassettes
rtk git commit -m "✅ ReAct Phase 3 exit: VCR smoke green — live loop completes and gate parks (spec §12)"
```

---

## Self-Review Notes

- **Spec coverage:** design §3.1→Task 1; §3.2→Task 2; §3.3→Tasks 3–4; §3.4→Task 5; §3.5 gate→Task 6; §4.3+gem→Task 7; §4.5→Task 8; §4.4→Task 9; §4.2→Task 10; §4.1→Task 11; §5 demo tools→Task 12; §4.6→Task 13; §4.7 facade→Task 14; §4.7 job→Task 15; §5 smoke + exit criterion→Task 16; §4.8 container finalized across Tasks 5/8/9/11/13. Deferred table (§6) intentionally has no tasks.
- **Known verify-at-implementation points** (flagged in the design as such): the `Dry::Validation.Contract` block-capture behavior (Task 7 steps 2/4 notes) and the projection invariant error class (Task 5 step 1 note). Both have explicit in-task verification instructions.
- **Type consistency:** the outcome protocol (`true|false|nil`) is defined in Task 10 and consumed with the same semantics in Tasks 11 and 16; the schema convention is defined in Task 7 and used verbatim in Tasks 10 and 12; `signal_factory.call(root_chat_id:, run_at:)` and `session_factory.call(chat, config:, gate:, signal:)` match the keyword contracts pinned in `run_agent_spec.rb`.
