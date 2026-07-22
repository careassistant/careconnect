# Multi-Task Host Scheduler (Option Y) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let one staff member juggle several assistant tasks — a new request arriving while a confirmation is pending starts a *new* task-chat instead of being destroyed as a denial, and any parked task can be picked back up from its exact state.

**Architecture:** Each task is an independent `ReAct::AssistantAgent` root chat (the ReAct engine is untouched). A deterministic host scheduler (`ReAct::TaskScheduler`, called from `ReAct::ChatJob`) routes each staff message to the focused task-chat or spawns a new one, using a locally-run cross-encoder (`ReAct::Infrastructure::ResponseGate`) to decide "answers the parked prompt vs. new request." A small tenant-scoped `ReAct::Task` table tracks each task-chat's status for the list view and reminders.

**Tech Stack:** Rails 8, RSpec + FactoryBot, `ros-apartment` (tenant schemas), `informers` gem (local ONNX cross-encoder — `jinaai/jina-reranker-v2-base-multilingual`), ActionCable (`Assistant::ChatChannel`).

## Global Constraints

- **Ruby via RVM** — every ruby/rspec command runs through `with-rvm` (e.g. `with-rvm bin/rspec ...`). Never call `bin/rspec` directly.
- **Multi-tenancy** — specs run in the `acme-test-01` tenant (auto-active via `spec/support/database_cleaner.rb`). `assistant_chats` and `re_act_tasks` are **tenant-scoped** (NOT in `config/initializers/apartment.rb` `excluded_models`). `account` is a **public** model — reference it by id only, no cross-schema FK.
- **ReAct engine is untouched** — no new engine primitives, no cascade changes. All new behavior lives in the host (`ReAct::ChatJob`, `ReAct::TaskScheduler`) and the ported detector.
- **No new `Assistant::` dependency** — the detector is *copied* into the ReAct domain; the only permitted `Assistant::` reference in the host stays `Assistant::ChatChannel` (already used).
- **Deterministic decisions only** — routing uses regex fast-paths + the cross-encoder; never an LLM call for routing.
- **Zeitwerk namespacing** — under `app/domains/re_act/`, `models/` collapses to `ReAct::` (e.g. `models/task.rb` → `ReAct::Task`) and `services/` collapses so `services/infrastructure/x.rb` → `ReAct::Infrastructure::X` (mirrors `ReAct::Infrastructure::Tools::RubyLLMToolAdapter`).
- **Frozen string literals** — start every new `.rb` file with `# frozen_string_literal: true`.
- **Commits** — the user commits/reviews; this plan's commit steps stage + commit on the current feature branch (`re_act-chat-multi-task`). Use gitmoji prefixes; **no** `Co-Authored-By` line.

---

## File Structure

- `app/domains/re_act/services/infrastructure/reranker.rb` — `ReAct::Infrastructure::Reranker`: thin wrapper over the local `informers` reranking pipeline. (ported)
- `app/domains/re_act/services/infrastructure/response_gate.rb` — `ReAct::Infrastructure::ResponseGate`: bounded-options answer-vs-shift decision over the reranker. (ported, options-path only)
- `db/migrate/20260722120000_create_re_act_tasks.rb` — the `re_act_tasks` table.
- `app/domains/re_act/models/task.rb` — `ReAct::Task`: reference to a task's root chat + display/lifecycle metadata.
- `app/domains/re_act/services/application/task_scheduler.rb` — `ReAct::TaskScheduler`: the routing brain (pick focused/new, manage Task rows).
- `app/domains/re_act/jobs/chat_job.rb` — MODIFY: delegate chat resolution to the scheduler; record task outcome; task-list + reminder broadcast; `resume` keyword.
- Specs mirror each under `spec/domains/re_act/...`.

---

### Task 1: Port `ReAct::Infrastructure::Reranker`

**Files:**
- Create: `app/domains/re_act/services/infrastructure/reranker.rb`
- Test: `spec/domains/re_act/infrastructure/reranker_spec.rb`

**Interfaces:**
- Produces: `ReAct::Infrastructure::Reranker.rank(query, documents) -> Array<Hash{doc_id:, score:, text:}>` (sorted, best first); `ReAct::Infrastructure::Reranker::Error < StandardError`.

- [ ] **Step 1: Write the failing test**

```ruby
# spec/domains/re_act/infrastructure/reranker_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Reranker do
  describe ".rank guards (no model load)" do
    it "returns [] for a blank query" do
      expect(described_class.rank("  ", ["a doc"])).to eq([])
    end

    it "returns [] for empty documents" do
      expect(described_class.rank("a query", [])).to eq([])
    end
  end

  describe ".rank (real model)", :reranker do
    it "ranks a relevant document above an unrelated one" do
      result = described_class.rank("Who created Ruby?", ["Matz created the Ruby language", "Bananas are yellow"])
      expect(result.first[:text]).to eq("Matz created the Ruby language")
      expect(result.first[:score]).to be > result.last[:score]
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/infrastructure/reranker_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Infrastructure::Reranker`.

- [ ] **Step 3: Write minimal implementation**

```ruby
# app/domains/re_act/services/infrastructure/reranker.rb
# frozen_string_literal: true

module ReAct
  module Infrastructure
    # Thin wrapper over the local `informers` cross-encoder reranker.
    # Copied from Assistant::Reranker to keep the ReAct domain self-contained
    # (no new Assistant:: dependency). No API call.
    module Reranker
      module_function

      Error = Class.new(StandardError)

      MODEL_ID = "jinaai/jina-reranker-v2-base-multilingual"

      def rank(query, documents)
        docs = Array(documents).map(&:to_s)
        return [] if query.to_s.strip.empty? || docs.empty?

        pipeline.call(query.to_s, docs, return_documents: true)
      rescue => e
        raise Error, "Reranker failed for query=#{query.to_s.truncate(80).inspect}: #{e.message}"
      end

      def pipeline
        @pipeline ||= Informers.pipeline("reranking", MODEL_ID)
      end
    end
  end
end
```

- [ ] **Step 4: Run the guard tests (skip the tagged real-model one)**

Run: `with-rvm bin/rspec spec/domains/re_act/infrastructure/reranker_spec.rb -e "guards"`
Expected: 2 examples, 0 failures. (The `:reranker`-tagged example is excluded by default config, same as the Assistant copy.)

- [ ] **Step 5: Commit**

```bash
git add app/domains/re_act/services/infrastructure/reranker.rb spec/domains/re_act/infrastructure/reranker_spec.rb
git commit -m "✨ Port Reranker into ReAct domain (local cross-encoder)"
```

---

### Task 2: Port `ReAct::Infrastructure::ResponseGate` (options path only)

**Files:**
- Create: `app/domains/re_act/services/infrastructure/response_gate.rb`
- Test: `spec/domains/re_act/infrastructure/response_gate_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Infrastructure::Reranker.rank` (Task 1).
- Produces: `ReAct::Infrastructure::ResponseGate.response_to_options?(reply, option_labels) -> Boolean`; constants `SENTINEL` (String), `MARGIN` (Float).

- [ ] **Step 1: Write the failing test**

```ruby
# spec/domains/re_act/infrastructure/response_gate_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::ResponseGate do
  def ranked(*text_score_pairs)
    text_score_pairs
      .each_with_index
      .map { |(text, score), i| {doc_id: i, score: score, text: text} }
      .sort_by { |r| -r[:score] }
  end

  let(:sentinel) { described_class::SENTINEL }

  it "is a response when an option ranks above the sentinel by the margin" do
    allow(ReAct::Infrastructure::Reranker).to receive(:rank).and_return(ranked(["1. Approve", 0.62], [sentinel, 0.01]))
    expect(described_class.response_to_options?("yes", %w[Approve Deny])).to be(true)
  end

  it "is a shift when the sentinel wins" do
    allow(ReAct::Infrastructure::Reranker).to receive(:rank).and_return(ranked(["1. Approve", 0.01], [sentinel, 0.40]))
    expect(described_class.response_to_options?("queue customer mark", %w[Approve Deny])).to be(false)
  end

  it "is a shift when the lead over the sentinel is below the margin" do
    allow(ReAct::Infrastructure::Reranker).to receive(:rank).and_return(ranked(["1. Approve", 0.20], [sentinel, 0.19]))
    expect(described_class.response_to_options?("borderline", %w[Approve Deny])).to be(false)
  end

  it "numbers the option labels before ranking" do
    expect(ReAct::Infrastructure::Reranker).to receive(:rank)
      .with("yes", ["1. Approve", "2. Deny", sentinel])
      .and_return(ranked(["1. Approve", 0.62], [sentinel, 0.01]))
    described_class.response_to_options?("yes", %w[Approve Deny])
  end

  it "safe-defaults to a response when the reranker fails" do
    allow(ReAct::Infrastructure::Reranker).to receive(:rank).and_raise(ReAct::Infrastructure::Reranker::Error, "boom")
    expect(described_class.response_to_options?("anything", %w[Approve Deny])).to be(true)
  end

  it "is not a response when the reply is blank or there are no options" do
    expect(described_class.response_to_options?("  ", %w[Approve Deny])).to be(false)
    expect(described_class.response_to_options?("yes", [])).to be(false)
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/infrastructure/response_gate_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Infrastructure::ResponseGate`.

- [ ] **Step 3: Write minimal implementation**

```ruby
# app/domains/re_act/services/infrastructure/response_gate.rb
# frozen_string_literal: true

module ReAct
  module Infrastructure
    # Decides "is this reply answering the pending prompt, or a new request?"
    # against a fixed set of option labels, via the cross-encoder reranker.
    # Copied from Assistant::ResponseGate — only the bounded-options path;
    # the open-ended prompt/pronoun/catalog machinery is intentionally dropped
    # (confirmations and asks always have fixed option labels here).
    module ResponseGate
      module_function

      SENTINEL = "a different or unrelated task"
      MARGIN   = 0.03

      def response_to_options?(reply, option_labels)
        labels = Array(option_labels).each_with_index.map { |label, i| "#{i + 1}. #{label}" }
        picks_context?(reply, labels)
      end

      def picks_context?(reply, context_docs)
        return false if reply.to_s.strip.empty? || context_docs.empty?

        ranked   = Reranker.rank(reply, context_docs + [SENTINEL])
        top      = ranked.first
        sentinel = ranked.find { |r| r[:text] == SENTINEL }
        return false if top.nil? || sentinel.nil?

        top[:text] != SENTINEL && (top[:score] - sentinel[:score]) >= MARGIN
      rescue Reranker::Error
        true # safe-default: treat as a response, never silently drop the prompt
      end

      private_class_method :picks_context?
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/infrastructure/response_gate_spec.rb`
Expected: 6 examples, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add app/domains/re_act/services/infrastructure/response_gate.rb spec/domains/re_act/infrastructure/response_gate_spec.rb
git commit -m "✨ Port ResponseGate (options path) into ReAct domain"
```

---

### Task 3: `ReAct::Task` model + migration

**Files:**
- Create: `db/migrate/20260722120000_create_re_act_tasks.rb`
- Create: `app/domains/re_act/models/task.rb`
- Test: `spec/domains/re_act/models/task_spec.rb`

**Interfaces:**
- Produces: `ReAct::Task` with `enum :status, {active:, parked:, done:, cancelled:}`; `belongs_to :root_chat, class_name: "ReAct::Chat"`; columns `account_id:bigint`, `label:string`, `position:integer`; scopes `.for_account(account)`, `.open` (active+parked, recency desc), `.pending_or_parked`.

- [ ] **Step 1: Write the migration**

```ruby
# db/migrate/20260722120000_create_re_act_tasks.rb
# frozen_string_literal: true

class CreateReActTasks < ActiveRecord::Migration[8.0]
  def change
    create_table :re_act_tasks do |t|
      # account is a PUBLIC model (cross-schema) — column only, no FK constraint.
      t.bigint :account_id, null: false, index: true
      # root_chat lives in this tenant's assistant_chats — index, no FK (matches
      # the app's belongs_to convention of index-without-constraint).
      t.references :root_chat, null: false, index: true
      t.string  :label,  null: false
      t.integer :status, null: false, default: 0
      t.integer :position
      t.timestamps
    end
  end
end
```

- [ ] **Step 2: Run the migration**

Run: `with-rvm bin/rails db:migrate && RAILS_ENV=test with-rvm bin/rails db:migrate`
Expected: `create_table(:re_act_tasks)` succeeds for the public and tenant schemas; no error.

- [ ] **Step 3: Write the failing model test**

```ruby
# spec/domains/re_act/models/task_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Task do
  let(:account) { create(:account) }

  def task_for(chat, status: :active, label: "start Neil")
    described_class.create!(account_id: account.id, root_chat: chat, status:, label:)
  end

  def chat(goal: "t")
    ReAct.spawn(ReAct::AssistantAgent, goal:, account:)
  end

  it "belongs to its root chat and exposes the account id" do
    c = chat
    t = task_for(c)
    expect(t.root_chat).to eq(c)
    expect(t.account_id).to eq(account.id)
  end

  it "defaults to active and transitions through the statuses" do
    t = task_for(chat)
    expect(t).to be_active
    t.parked!
    expect(t).to be_parked
    t.done!
    expect(t).to be_done
  end

  it ".for_account scopes to one account" do
    mine  = task_for(chat)
    other = create(:account)
    described_class.create!(account_id: other.id, root_chat: chat, label: "x")
    expect(described_class.for_account(account)).to contain_exactly(mine)
  end

  it ".open returns active + parked, most-recently-updated first, excluding done/cancelled" do
    old_parked = task_for(chat, status: :parked, label: "old")
    old_parked.update!(updated_at: 1.hour.ago)
    fresh = task_for(chat, status: :active, label: "fresh")
    task_for(chat, status: :done, label: "gone")
    expect(described_class.for_account(account).open.to_a).to eq([fresh, old_parked])
  end
end
```

- [ ] **Step 4: Run test to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/models/task_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Task`.

- [ ] **Step 5: Write the model**

```ruby
# app/domains/re_act/models/task.rb
# frozen_string_literal: true

module ReAct
  # A tracked staff intent for a conversation — a thin reference to the
  # AssistantAgent root chat that handles it, plus display/lifecycle metadata.
  # Host-authored (ReAct::TaskScheduler), never written by an LLM. The chat is
  # the source of truth; `status` mirrors it for the list view and reminders.
  class Task < ApplicationRecord
    self.table_name = "re_act_tasks"

    enum :status, {active: 0, parked: 1, done: 2, cancelled: 3}, default: :active

    belongs_to :root_chat, class_name: "ReAct::Chat"

    validates :label, presence: true
    validates :account_id, presence: true

    scope :for_account, ->(account) { where(account_id: account.id) }
    scope :open, -> { where(status: %i[active parked]).order(updated_at: :desc, id: :desc) }
    scope :pending_or_parked, -> { where(status: %i[active parked]) }
  end
end
```

- [ ] **Step 6: Run test to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/models/task_spec.rb`
Expected: 4 examples, 0 failures.

- [ ] **Step 7: Commit**

```bash
git add db/migrate/20260722120000_create_re_act_tasks.rb app/domains/re_act/models/task.rb spec/domains/re_act/models/task_spec.rb db/schema.rb
git commit -m "✨ Add ReAct::Task (tenant-scoped task-chat reference)"
```

---

### Task 4: `ReAct::TaskScheduler` — routing

**Files:**
- Create: `app/domains/re_act/services/application/task_scheduler.rb`
- Test: `spec/domains/re_act/application/task_scheduler_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Task` (Task 3), `ReAct::Infrastructure::ResponseGate.response_to_options?` (Task 2), `ReAct.spawn`, `ReAct::AssistantAgent`, `ReAct::Chat`.
- Produces:
  - `ReAct::TaskScheduler.new(account:)`
  - `#route(message) -> ReAct::TaskScheduler::Routing` where `Routing = Struct.new(:task, :chat, keyword_init: true)` — the chat to hand `message` to (ReAct.run decides decision-vs-turn from `chat.resumable?`), and its Task row.
  - `#record_outcome(task:, envelope:) -> void` — updates the Task status/label from a run envelope.
  - Constants `IDLE_AFTER = 6.hours`, `AFFIRMATIVE`, `NEGATIVE` (regexes).

**Routing rule (design §3, core):** with the account's open tasks by recency, `focused = open.first`. If `focused` is parked and `message` answers its pending prompt → route to `focused`. If `focused` is parked and `message` does NOT answer it → **spawn a new task** (the interruption). Otherwise (no open task, or focused is active/idle) → continue/spawn the focused chat, exactly as today. A focused chat idle > `IDLE_AFTER` is closed and replaced (preserves today's rollover).

- [ ] **Step 1: Write the failing test**

```ruby
# spec/domains/re_act/application/task_scheduler_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::TaskScheduler do
  let(:account) { create(:account) }
  subject(:scheduler) { described_class.new(account:) }

  def spawn_chat(goal: "start Neil")
    ReAct.spawn(ReAct::AssistantAgent, goal:, account:)
  end

  # A task whose chat is parked on a confirmation.
  def parked_task(label: "start Neil")
    chat = spawn_chat
    chat.update!(status: :awaiting_confirmation)
    ReAct::Task.create!(account_id: account.id, root_chat: chat, status: :parked, label:)
  end

  describe "#route" do
    it "spawns the first task when the account has none" do
      routing = scheduler.route("queue Carl for a haircut")
      expect(routing.chat.agent).to eq("ReAct::AssistantAgent")
      expect(routing.task.root_chat).to eq(routing.chat)
      expect(routing.task).to be_active
      expect(ReAct::Task.for_account(account).count).to eq(1)
    end

    it "continues the focused chat when nothing is parked" do
      first = scheduler.route("start Neil")   # active, not parked
      second = scheduler.route("now finish it")
      expect(second.chat).to eq(first.chat)
      expect(ReAct::Task.for_account(account).count).to eq(1)
    end

    it "routes an answer to the focused parked task" do
      task = parked_task
      allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(true)
      routing = scheduler.route("no, she's on leave")
      expect(routing.chat).to eq(task.root_chat)
      expect(routing.task).to eq(task)
    end

    it "spawns a NEW task when the message is not an answer to the focused parked task" do
      parked = parked_task(label: "start Neil")
      allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(false)
      routing = scheduler.route("queue customer mark")
      expect(routing.chat).not_to eq(parked.root_chat)
      expect(routing.chat.agent).to eq("ReAct::AssistantAgent")
      expect(parked.reload).to be_parked           # the parked task is untouched
      expect(ReAct::Task.for_account(account).open.map(&:label)).to include("start Neil")
    end

    it "treats an affirmative as an answer to the focused parked task without the reranker" do
      task = parked_task
      expect(ReAct::Infrastructure::ResponseGate).not_to receive(:response_to_options?)
      routing = scheduler.route("yes")
      expect(routing.chat).to eq(task.root_chat)
    end

    it "closes an idle focused chat and spawns fresh" do
      first = scheduler.route("old business")
      first.chat.messages.create!(role: "assistant", content: "Done.", created_at: 7.hours.ago)
      first.task.update!(updated_at: 7.hours.ago)

      routing = scheduler.route("new business")
      expect(routing.chat).not_to eq(first.chat)
      expect(first.chat.reload.status).to eq("closed")
      expect(first.task.reload).to be_cancelled
    end
  end

  describe "#record_outcome" do
    it "marks a task done on a completed envelope" do
      task = parked_task
      scheduler.record_outcome(task:, envelope: {status: :completed, message: "Started."})
      expect(task.reload).to be_done
    end

    it "marks a task parked on a suspension envelope and refreshes the label" do
      task = ReAct::Task.create!(account_id: account.id, root_chat: spawn_chat, status: :active, label: "old")
      scheduler.record_outcome(task:, envelope: {status: :awaiting_confirmation, message: "Start Neil with Alice?"})
      expect(task.reload).to be_parked
      expect(task.label).to eq("Start Neil with Alice?")
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/application/task_scheduler_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::TaskScheduler`.

- [ ] **Step 3: Write the implementation**

```ruby
# app/domains/re_act/services/application/task_scheduler.rb
# frozen_string_literal: true

module ReAct
  # Deterministic host-side scheduler over a staff member's task-chats (Option Y).
  # Each task is an independent AssistantAgent root chat; this picks which one a
  # message belongs to (or spawns a new one) and keeps the ReAct::Task rows in
  # sync. Never calls an LLM — routing is regex fast-paths + the local
  # cross-encoder ResponseGate.
  class TaskScheduler
    Routing = Struct.new(:task, :chat, keyword_init: true)

    IDLE_AFTER = 6.hours

    # Anchored, mirrors ChatJob::AFFIRMATIVE / the new NEGATIVE — a confirmation
    # decision is a response to the focused parked task, no reranker needed.
    AFFIRMATIVE = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i
    NEGATIVE    = /\A\s*(no|nope|don't|do not|deny|cancel|stop|hindi|huwag)\b/i

    CONFIRM_LABELS = %w[Approve Deny].freeze

    def initialize(account:)
      @account = account
    end

    # → Routing. The caller hands routing.chat + the message to ReAct.run, which
    # applies it as a decision (parked chat) or a fresh turn (idle chat).
    def route(message)
      focused = open_tasks.first

      return spawn_task(message) if focused.nil? || stale?(focused)

      if parked?(focused.root_chat)
        return Routing.new(task: touch(focused), chat: focused.root_chat) if answers?(message, focused.root_chat)

        return spawn_task(message) # interruption of a parked task → a new parallel task
      end

      Routing.new(task: touch(focused), chat: focused.root_chat) # idle/active focused → continue it
    end

    def record_outcome(task:, envelope:)
      case envelope[:status]
      when :completed, :halted, :closed, :failed
        task.update!(status: envelope[:status] == :completed ? :done : :cancelled)
      when :awaiting_confirmation, :awaiting_input
        task.update!(status: :parked, label: envelope[:message].presence || task.label)
      else
        task.update!(status: :active)
      end
    end

    private

    attr_reader :account

    def open_tasks
      Task.for_account(account).open.includes(:root_chat).to_a
    end

    def spawn_task(message)
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: ChatJob::ASSISTANT_GOAL, account:)
      task = Task.create!(account_id: account.id, root_chat: chat, status: :active, label: message.to_s.truncate(80))
      Routing.new(task:, chat:)
    end

    def touch(task)
      task.update!(status: :active, updated_at: Time.current)
      task
    end

    def stale?(task)
      last = task.root_chat.messages.maximum(:created_at) || task.root_chat.created_at
      close_task!(task) if last < IDLE_AFTER.ago
      task.cancelled?
    end

    def close_task!(task)
      task.root_chat.close!
      task.update!(status: :cancelled)
    end

    def parked?(chat)
      chat.status == "awaiting_confirmation" ||
        chat.status == "awaiting_input" ||
        (chat.status == "blocked" && pending_descendant_confirmation?(chat))
    end

    def pending_descendant_confirmation?(chat)
      chat.tree.any? { |c| c.status == "awaiting_confirmation" }
    end

    def answers?(message, chat)
      return true if AFFIRMATIVE.match?(message.to_s) || NEGATIVE.match?(message.to_s)

      Infrastructure::ResponseGate.response_to_options?(message, option_labels(chat))
    end

    # A confirmation's options are fixed; an ask carries its own options.
    def option_labels(chat)
      pending = chat.tree.find { |c| %w[awaiting_confirmation awaiting_input].include?(c.status) } || chat
      return CONFIRM_LABELS unless pending.status == "awaiting_input"

      Array(pending.pending_tool_call&.arguments&.dig("options"))
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/application/task_scheduler_spec.rb`
Expected: 8 examples, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add app/domains/re_act/services/application/task_scheduler.rb spec/domains/re_act/application/task_scheduler_spec.rb
git commit -m "✨ Add ReAct::TaskScheduler routing (focused/new task)"
```

---

### Task 5: Wire `ChatJob` to the scheduler

**Files:**
- Modify: `app/domains/re_act/jobs/chat_job.rb` (replace `resume_or_spawn`/`resolve_chat` usage in `perform`; record task outcome)
- Test: `spec/domains/re_act/jobs/chat_job_spec.rb` (add multi-task examples; existing examples must stay green)

**Interfaces:**
- Consumes: `ReAct::TaskScheduler#route`, `#record_outcome` (Task 4).
- Produces: no new public interface; `perform` now resolves the chat via the scheduler and records the task outcome after `ReAct.run`.

- [ ] **Step 1: Write the failing test (the original bug scenario)**

```ruby
# append inside RSpec.describe ReAct::ChatJob do ... end
# The file-level `before` already stubs ReAct.run → {status: :completed};
# these examples stub the detector verdict so no real model loads.
describe "multi-task scheduling" do
  it "starts a new task-chat instead of denying the parked one" do
    # First turn parks a confirmation on chat A (simulate by parking directly).
    chat_a = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
    chat_a.update!(status: :awaiting_confirmation)
    ReAct::Task.create!(account_id: account.id, root_chat: chat_a, status: :parked, label: "start Neil")

    allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(false)
    allow(ReAct).to receive(:run).and_return({status: :completed, message: "Mark queued."})

    described_class.new.perform(account.id, {"message" => "queue customer mark"})

    # chat A is untouched (still parked, no denial injected)
    expect(chat_a.reload.status).to eq("awaiting_confirmation")
    # a new task-chat handled "queue customer mark"
    new_task = ReAct::Task.for_account(account).where.not(root_chat_id: chat_a.id).sole
    expect(ReAct).to have_received(:run).with(chat: new_task.root_chat, run_at: kind_of(Time), message: "queue customer mark")
  end

  it "records the task's outcome from the run envelope" do
    allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "Start Neil with Alice?"})
    described_class.new.perform(account.id, {"message" => "start neil with alice"})
    task = ReAct::Task.for_account(account).sole
    expect(task).to be_parked
    expect(task.label).to eq("Start Neil with Alice?")
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/chat_job_spec.rb -e "multi-task scheduling"`
Expected: FAIL — the new task-chat is not created / message routed to `chat_a` (old behavior).

- [ ] **Step 3: Modify `perform` to route via the scheduler**

In `app/domains/re_act/jobs/chat_job.rb`, replace the `else` branch body of `perform` (the `chat = resume_or_spawn(...)` block, `chat_job.rb:65-78`) with:

```ruby
        else
          routing = ReAct::TaskScheduler.new(account:).route(message)
          chat    = routing.chat
          message = normalize_decision(chat, message)

          set_sentry_context(chat, message)
          envelope = ReAct.run(chat:, run_at: Time.zone.now, message:) do |steps|
            Broadcaster.push
            broadcast_trace(steps)
          end
          ReAct::TaskScheduler.new(account:).record_outcome(task: routing.task, envelope:)
          broadcast_outcome(chat, envelope)
          clear_fence(chat, envelope)
        end
```

Leave `resume_or_spawn`, `resolve_chat`, `idle?` in place for now (still referenced by nothing after this change — remove in Step 5 only if unused; `find_chat` is used elsewhere). Do not touch `reset_chat`.

- [ ] **Step 4: Run the new + existing tests**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/chat_job_spec.rb`
Expected: all examples pass — the two new multi-task examples AND every existing example (spawn-first, resume-engaged, idle-rollover, confirm-normalization, etc.), because with a single open task the scheduler continues/spawns exactly as before.

- [ ] **Step 5: Remove now-dead `resume_or_spawn`/`resolve_chat`/`idle?` if unused**

Search: `with-rvm grep -rn "resume_or_spawn\|resolve_chat\|def idle?" app/domains/re_act/jobs/chat_job.rb`
If only their definitions remain (no callers), delete the three private methods. Re-run the file's specs.

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/chat_job_spec.rb`
Expected: still all green.

- [ ] **Step 6: Commit**

```bash
git add app/domains/re_act/jobs/chat_job.rb spec/domains/re_act/jobs/chat_job_spec.rb
git commit -m "✨ Route ChatJob through TaskScheduler; new task on parked-interruption"
```

---

### Task 6: Task-list broadcast, reminder, and `resume` keyword

**Files:**
- Modify: `app/domains/re_act/jobs/chat_job.rb` (`RESUME` keyword short-circuit; append task list + reminder to the outcome broadcast)
- Test: `spec/domains/re_act/jobs/chat_job_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Task.for_account(account).open`, `ReAct::TaskScheduler` (Task 4).
- Produces: outcome broadcasts gain `content.tasks` (array of `{id:, label:, status:}`) and, on completion with other parked tasks, a `reminder` string; a `RESUME` regex routes a bare `resume`/`retry` to the oldest parked task.

- [ ] **Step 1: Write the failing test**

```ruby
# append inside RSpec.describe ReAct::ChatJob do ... end
describe "task list + resume" do
  let(:organization) { account.current_tenant }

  it "attaches the open task list to the completion broadcast" do
    allow(ReAct).to receive(:run).and_return({status: :completed, message: "Mark queued."})
    allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(false)
    parked = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
    parked.update!(status: :awaiting_confirmation)
    ReAct::Task.create!(account_id: account.id, root_chat: parked, status: :parked, label: "Start Neil with Alice?")

    expect { described_class.new.perform(account.id, {"message" => "queue mark"}) }
      .to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with { |data| expect(data.dig(:reply, :content, :tasks)&.map { |t| t[:label] }).to include("Start Neil with Alice?") }
  end

  it "re-focuses and re-surfaces the oldest parked task's prompt on 'resume' (no engine re-run)" do
    parked = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
    parked.update!(status: :awaiting_confirmation)
    parked.messages.by(:assistant).create!(content: "Start Neil with Alice?", kind: "confirmation")
    task = ReAct::Task.create!(account_id: account.id, root_chat: parked, status: :parked, label: "Start Neil with Alice?")
    task.update!(updated_at: 1.hour.ago)

    expect(ReAct).not_to receive(:run)
    expect { described_class.new.perform(account.id, {"message" => "resume"}) }
      .to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with { |data| expect(data.dig(:reply, :text)).to eq("Start Neil with Alice?") }

    expect(task.reload.updated_at).to be > 2.minutes.ago # re-focused
    expect(task).to be_parked                              # still parked, ready to approve
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/chat_job_spec.rb -e "task list + resume"`
Expected: FAIL — no `content.tasks`; `resume` treated as a normal message.

- [ ] **Step 3: Add the `RESUME` keyword and task-list attachment**

In `app/domains/re_act/jobs/chat_job.rb`:

1. Add the constant near `RESET` (`chat_job.rb:30`):

```ruby
    RESUME = /\A\s*(resume|retry|continue)\s*[.!]?\s*\z/i
```

2. Turn the `if reset?(message)` / `else` in `perform` into a three-way branch. The existing `if reset?(message)` block and the `else` block from Task 5 are unchanged; insert an `elsif` between them:

```ruby
        if reset?(message)
          reset_chat(account)
        elsif resume?(message)
          resume_focused_parked(account)
        else
          # ... the entire Task 5 `else` body, unchanged (scheduler route → ReAct.run → record_outcome → broadcast → clear_fence) ...
        end
```

3. Add these private methods. `resume` does NOT re-run the engine (a parked chat has no supported no-decision resume) — it re-focuses the task and re-broadcasts the prompt already stored on the parked chat, so the next `yes`/`no` routes to it via the scheduler:

```ruby
    def resume?(message)
      RESUME.match?(message.to_s)
    end

    def resume_focused_parked(account)
      task = ReAct::Task.for_account(account).where(status: :parked).order(:updated_at, :id).first
      return broadcast_outcome_noop unless task

      task.touch # re-focus: becomes the scheduler's `open.first`
      message = suspension_message(task.root_chat)
      Assistant::ChatChannel.broadcast_to(
        Organization.current,
        thinking: false,
        reply: {
          id: message&.id,
          role: "assistant",
          content: {options: reparked_options(task.root_chat)},
          text: message&.content,
          time: ((message&.created_at || Time.zone.now).to_f * 1000).to_i
        }
      )
    end

    def reparked_options(chat)
      pending = chat.tree.find { |c| %w[awaiting_confirmation awaiting_input].include?(c.status) }
      return CONFIRM_OPTIONS unless pending&.status == "awaiting_input"

      Array(pending.pending_tool_call&.arguments&.dig("options"))
    end

    def broadcast_outcome_noop
      Assistant::ChatChannel.broadcast_to(Organization.current, thinking: false, clear_trace: true)
    end

    def open_tasks_payload(account)
      ReAct::Task.for_account(account).open.map { |t| {id: t.id, label: t.label, status: t.status} }
    end
```

(`suspension_message` and `CONFIRM_OPTIONS` already exist in `ChatJob` — `chat_job.rb:307` and `:47`.)

4. In `final_reply_for` (`chat_job.rb:229`), merge the task list and reminder into the reply `content`. Change the `content:` line to:

```ruby
        content: {charts: charts, tasks: open_tasks_payload(chat.account), reminder: reminder_for(chat.account)}.compact_blank,
```

5. Add `reminder_for`:

```ruby
    def reminder_for(account)
      parked = ReAct::Task.for_account(account).where(status: :parked).order(:updated_at, :id)
      return nil if parked.empty?

      noun = parked.size == 1 ? "a task" : "#{parked.size} tasks"
      "You still have #{noun} waiting: #{parked.map(&:label).to_sentence}. Reply “resume” to pick it up."
    end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/chat_job_spec.rb -e "task list + resume"`
Expected: 2 examples pass.

- [ ] **Step 5: Run the whole file + touched-file rubocop**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/chat_job_spec.rb && with-rvm bundle exec rubocop app/domains/re_act/jobs/chat_job.rb app/domains/re_act/services/application/task_scheduler.rb`
Expected: specs green; rubocop clean (fix any offenses, e.g. `ClassLength` may need the existing `rubocop:disable` extended).

- [ ] **Step 6: Commit**

```bash
git add app/domains/re_act/jobs/chat_job.rb spec/domains/re_act/jobs/chat_job_spec.rb
git commit -m "✨ Task-list broadcast, reminder, and resume keyword"
```

---

### Task 7 (optional — spec §3 step 4): switch to a non-focused parked task by talking about it

Include this only if you want implicit switching among several parked tasks now; the core plan already supports explicit switching via `resume`. This adds the "rank the message against every *other* parked task" branch.

**Files:**
- Modify: `app/domains/re_act/services/application/task_scheduler.rb` (`#route`)
- Test: `spec/domains/re_act/application/task_scheduler_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Infrastructure::Reranker.rank` (for cross-task ranking) or repeated `ResponseGate.response_to_options?` per parked task.

- [ ] **Step 1: Write the failing test**

Cross-task matching cannot use `Approve`/`Deny` labels (identical across parked confirmations). It ranks the message against each parked task's distinctive **label** instead, reusing `ResponseGate.response_to_options?` with the label as the single option.

```ruby
# append inside RSpec.describe ReAct::TaskScheduler do ... end
it "switches to another parked task whose label the message clearly answers" do
  neil = parked_task(label: "start Neil")               # focused (most recent)
  bob_chat = spawn_chat(goal: "start Bob")
  bob_chat.update!(status: :awaiting_confirmation)
  bob = ReAct::Task.create!(account_id: account.id, root_chat: bob_chat, status: :parked, label: "start Bob")
  bob.update!(updated_at: 2.hours.ago)                  # older, not focused

  # Focused (Neil) is checked with Approve/Deny labels → no; the switch step
  # ranks against each task LABEL → only Bob's matches.
  allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?) do |_msg, labels|
    labels == ["start Bob"]
  end

  routing = scheduler.route("start bob please")
  expect(routing.chat).to eq(bob_chat)
  expect(routing.task).to eq(bob)
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/application/task_scheduler_spec.rb -e "switches to another parked task"`
Expected: FAIL — currently a non-answer to the focused parked task spawns a NEW task instead of switching.

- [ ] **Step 3: Add the switch branch to `#route`**

In the `parked?(focused.root_chat)` block, replace the `return spawn_task(message)` line with a switch check that ranks against parked task **labels**:

```ruby
        switch = switch_target(message)
        return Routing.new(task: touch(switch), chat: switch.root_chat) if switch

        return spawn_task(message) # not an answer to any parked task → new task
```

Add the private method:

```ruby
    def switch_target(message)
      open_tasks.drop(1).find do |t|
        parked?(t.root_chat) && Infrastructure::ResponseGate.response_to_options?(message, [t.label])
      end
    end
```

- [ ] **Step 4: Run to verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/application/task_scheduler_spec.rb`
Expected: all examples pass (the new switch example + the earlier core examples — the "spawn a NEW task" example still passes because in it no *other* parked task answers).

- [ ] **Step 5: Commit**

```bash
git add app/domains/re_act/services/application/task_scheduler.rb spec/domains/re_act/application/task_scheduler_spec.rb
git commit -m "✨ TaskScheduler: switch to a non-focused parked task on a matching answer"
```

---

## Final verification

- [ ] Run the full ReAct suite: `with-rvm bin/rspec spec/domains/re_act`
- [ ] Rubocop the changed files: `with-rvm bundle exec rubocop app/domains/re_act`
- [ ] Confirm `db/schema.rb` includes `re_act_tasks` and is committed.
- [ ] Manual smoke (optional, real models): with `:reranker` tests enabled, run the response-gate real-model example to confirm the local cross-encoder loads.
