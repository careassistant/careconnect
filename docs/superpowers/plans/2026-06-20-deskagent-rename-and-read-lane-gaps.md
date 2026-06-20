# DeskAgent Rename and Read-Lane Gap Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rename `Assistant::GuideAgent` to `Assistant::DeskAgent` and fix six read-lane prompt/contract gaps (currency, code formats, time anchor, knowledge voice, report reliability, error fallback).

**Architecture:** The read lane is a single tool-enabled agent on `mistral-small-latest`. Most fixes are prompt edits in the agent file plus two small tool-return additions and a knowledge-constant rewrite. The rename is mechanical (the app is not deployed, so no data migration for the persisted `agent:` column). VCR cassettes match on `[method uri]` only, so prompt edits do not invalidate existing cassettes; only brand-new assertions need fresh recordings.

**Tech Stack:** Ruby on Rails, RSpec + FactoryBot + VCR, RubyLLM agents, money-rails, ros-apartment multi-tenancy.

## Global Constraints

- Ruby runs under RVM — prefix every Ruby command with `with-rvm` (e.g. `with-rvm bundle exec rspec ...`).
- Tests run in the `acme-test-01` tenant (set up in `spec/support/database_cleaner.rb`).
- Do NOT auto-commit beyond the explicit commit steps below; the user reviews diffs. Commit messages use gitmoji (see recent history); do NOT add a `Co-Authored-By` trailer.
- Currency is money-rails-backed: `config.default_currency = :php`. `Organization` has NO `currency`/`default_currency`/`currency_code` method — never call `Organization.current.currency`.
- Real entity code prefixes: customer `C`, provider `P`, order `O`, session/`Calendar::Event` `Q` (all WITHOUT a hyphen); catalog service `SVC-`, product `PRD-`, invoice `I` (verbatim from `PlatformKnowledge` Codes section).
- Report concern thresholds live canonically in `PlatformKnowledge` (waiting > 20 min; queue ≥ 5; revenue is zero past 10:00 AM; no walk-ins past noon).
- Use the literal phrase "new customer"/"new customers" (no hyphen) in report copy.

---

### Task 1: Format revenue as money in `OrdersSummaryToday` (gap #1)

**Files:**
- Modify: `app/domains/assistant/services/tools/orders_summary_today.rb:11-23`
- Test: `spec/domains/assistant/tools/orders_summary_today_spec.rb`

**Interfaces:**
- Produces: `OrdersSummaryToday#execute` return hash gains key `revenue` (String) = `Money.new(revenue_cents, currency).format`. Existing keys `count`, `completed`, `revenue_cents`, `currency`, `recorded_at` are unchanged.

- [ ] **Step 1: Write the failing test**

Add inside `describe "#execute"` in `spec/domains/assistant/tools/orders_summary_today_spec.rb`:

```ruby
it "returns a money-formatted revenue string matching the currency" do
  create(:commerce_order).update_columns(status: "completed", total_cents: 125_00)

  result = described_class.new.execute
  expect(result[:revenue]).to eq(Money.new(125_00, result[:currency]).format)
  expect(result[:revenue]).to include("125")
end

it "formats zero revenue when there are no completed orders" do
  result = described_class.new.execute
  expect(result[:revenue]).to eq(Money.new(0, result[:currency]).format)
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/orders_summary_today_spec.rb -e "money-formatted revenue"`
Expected: FAIL — `result[:revenue]` is `nil`.

- [ ] **Step 3: Add the `revenue` key**

In `orders_summary_today.rb`, change the returned hash in `#execute` to include `revenue`:

```ruby
def execute
  today_range     = Time.zone.now.beginning_of_day..Time.zone.now
  scope           = Commerce::Order.where(created_at: today_range)
  completed_scope = scope.where(status: Commerce::Order.statuses[:completed])
  revenue_cents   = completed_scope.sum(:total_cents)
  currency        = org_currency

  {
    count: scope.count,
    completed: completed_scope.count,
    revenue_cents: revenue_cents,
    revenue: Money.new(revenue_cents, currency).format,
    currency: currency,
    recorded_at: Time.current.iso8601
  }
end
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/orders_summary_today_spec.rb`
Expected: PASS (all examples).

- [ ] **Step 5: Commit**

```bash
git add app/domains/assistant/services/tools/orders_summary_today.rb spec/domains/assistant/tools/orders_summary_today_spec.rb
git commit -m "✨ Add money-formatted revenue to OrdersSummaryToday"
```

---

### Task 2: Add `recorded_at` to `ListQueue` (gap #3, scoped-queue clock)

**Files:**
- Modify: `app/domains/assistant/services/tools/list_queue.rb:11-17`
- Test: `spec/domains/assistant/tools/list_queue_spec.rb`

**Interfaces:**
- Produces: `ListQueue#execute` return hash gains key `recorded_at` (String, ISO-8601). Existing keys `queue`, `total_waiting` unchanged.

- [ ] **Step 1: Write the failing test**

Add inside `describe "#execute"` (e.g. in the "with no queued customers" context) in `spec/domains/assistant/tools/list_queue_spec.rb`:

```ruby
it "includes an ISO-8601 recorded_at timestamp" do
  result = described_class.new.execute
  expect(result[:recorded_at]).to be_present
  expect { Time.iso8601(result[:recorded_at]) }.not_to raise_error
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/list_queue_spec.rb -e "recorded_at"`
Expected: FAIL — `result[:recorded_at]` is `nil`.

- [ ] **Step 3: Add the `recorded_at` key**

In `list_queue.rb`, update `#execute`:

```ruby
def execute
  events = queued_events.to_a
  {
    queue: events.map { |e| payload(e) },
    total_waiting: events.size,
    recorded_at: Time.current.iso8601
  }
end
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/list_queue_spec.rb`
Expected: PASS (all examples).

- [ ] **Step 5: Commit**

```bash
git add app/domains/assistant/services/tools/list_queue.rb spec/domains/assistant/tools/list_queue_spec.rb
git commit -m "✨ Add recorded_at timestamp to ListQueue"
```

---

### Task 3: Rewrite `PlatformKnowledge` voice and concern wording (gaps #4, #1-concern)

**Files:**
- Modify: `app/domains/assistant/services/platform_knowledge.rb:44-82`
- Test: `spec/domains/assistant/platform_knowledge_spec.rb` (create)

**Interfaces:**
- Produces: `PlatformKnowledge::CONTENT` (String) — same constant, rewritten body. No first-person action promises ("I'll …"); concern wording is currency-neutral ("revenue is zero", not "revenue is $0").

- [ ] **Step 1: Write the failing test**

Create `spec/domains/assistant/platform_knowledge_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PlatformKnowledge do
  subject(:content) { described_class::CONTENT }

  it "states the revenue concern in a currency-neutral way" do
    expect(content).to include("revenue is zero")
    expect(content).not_to include("revenue is $0")
  end

  it "describes capabilities without first-person action promises" do
    expect(content).not_to match(/\bI'll\b/)
    expect(content).not_to match(/\bI can't do those\b/)
  end

  it "still documents the core concepts and concern thresholds" do
    expect(content).to include("walk-in")
    expect(content).to include("regular")
    expect(content).to include("20 minutes")
    expect(content).to include("5 or more")
    expect(content).to include("past noon")
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/platform_knowledge_spec.rb`
Expected: FAIL — current CONTENT contains `I'll` and `revenue is $0`.

- [ ] **Step 3: Rewrite the affected sections**

In `platform_knowledge.rb`, replace the `## What you can ask me to do`, `## How-to`, and the revenue concern line. Use this exact replacement for the block from `## What you can ask me to do` (line 44) through the end of `## Business rules`:

```ruby
      ## What this assistant can do

      - Find, create, and update customers.
      - Queue a customer, cancel a queue entry, or transfer them to another provider.
      - Start a walk-in session and finish / check out a session.
      - Add services or products to an in-progress order.
      - Mark a provider late or unavailable (absent / sick / emergency leave).
      - Pull a daily report or a scoped stat (walk-ins, new customers, revenue, queue).

      Deletes, refunds, exports, and payment capture are not available here — those
      are done in the admin panel.

      ## How-to

      - Start a session: name the customer, the provider, and the service —
        e.g. "walk-in John with Alice for a haircut". A customer who isn't on file
        is added automatically as a new walk-in. If the provider is busy, the
        options are to queue anyway, pick the next available provider, or cancel.
      - Queue only (no session yet): "queue Carl" — provider and service are optional.
      - Cancel a queue entry: "remove Carl from the queue" — this asks for confirmation.
      - Transfer: "move Carl to Bob" reassigns their queued spot.
      - Finish / checkout: "finish Carl's session" or "close #Qabc1" — this asks for
        confirmation and needs an open cashier session.
      - Add items: "add a gel to order #OXYZ" — needs an open cashier session.
      - Attendance: "mark Jane late today" or "mark Jane absent today" — these ask
        for confirmation.

      ## Business rules

      - Cashier session: finishing a session and adding items to an order require a
        cashier to be checked in at the register first.
      - Attendance impact: marking a provider unavailable means they take no
        customers that day and forfeit their daily commission guarantee; marking
        them late affects that guarantee.
      - Report concerns — in a status report a concern is flagged when:
        - a customer has been waiting more than 20 minutes,
        - the queue has 5 or more people waiting,
        - revenue is zero and it is past 10:00 AM, or
        - there are no walk-ins and it is past noon.
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/platform_knowledge_spec.rb`
Expected: PASS (all examples).

- [ ] **Step 5: Commit**

```bash
git add app/domains/assistant/services/platform_knowledge.rb spec/domains/assistant/platform_knowledge_spec.rb
git commit -m "♻️ Neutral, currency-agnostic voice for PlatformKnowledge"
```

---

### Task 4: Rename `GuideAgent` → `DeskAgent` and fix the error fallback (rename + gap #6)

**Files:**
- Rename: `app/domains/assistant/services/guide_agent.rb` → `app/domains/assistant/services/desk_agent.rb`
- Modify: `app/domains/assistant/services/orchestrator.rb` (refs at :83, :222-240)
- Rename: `spec/domains/assistant/guide_agent_spec.rb` → `spec/domains/assistant/desk_agent_spec.rb`
- Rename: `spec/cassettes/assistant/guide_agent/` → `spec/cassettes/assistant/desk_agent/`
- Modify: `spec/domains/assistant/services/orchestrator_spec.rb` (any `GuideAgent` refs)
- Modify: `app/domains/assistant/ARCHITECTURE.md`

**Interfaces:**
- Consumes: nothing new.
- Produces: `Assistant::DeskAgent` class (replaces `GuideAgent`); `Assistant::DeskAgent::READ_FAILURE_REPLY` (String constant). Orchestrator helpers renamed `run_guide` → `run_desk`, `resolve_guide_chat` → `resolve_desk_chat`.

- [ ] **Step 1: Move the files with git**

```bash
git mv app/domains/assistant/services/guide_agent.rb app/domains/assistant/services/desk_agent.rb
git mv spec/domains/assistant/guide_agent_spec.rb spec/domains/assistant/desk_agent_spec.rb
git mv spec/cassettes/assistant/guide_agent spec/cassettes/assistant/desk_agent
```

- [ ] **Step 2: Rename the class and add the failure constant**

In `app/domains/assistant/services/desk_agent.rb`, change `class GuideAgent < RubyLLM::Agent` to `class DeskAgent < RubyLLM::Agent`, and add the constant just inside the class (above `chat_model Chat`):

```ruby
  class DeskAgent < RubyLLM::Agent
    include BaseAgent

    # Shown when a read turn (knowledge, lookup, or report) fails — neutral
    # for all three modes, unlike the platform-help META_REPLY.
    READ_FAILURE_REPLY = "I couldn't pull that just now — please try again in a moment."

    chat_model Chat
```

- [ ] **Step 3: Update the spec file to reference `DeskAgent` and the new cassette dir**

In `spec/domains/assistant/desk_agent_spec.rb`: change `RSpec.describe Assistant::GuideAgent` → `RSpec.describe Assistant::DeskAgent`, and update every `cassette_name:` from `assistant/guide_agent/...` → `assistant/desk_agent/...`.

- [ ] **Step 4: Update the orchestrator references**

In `app/domains/assistant/services/orchestrator.rb`:

Replace the guide route line (currently `:83`):

```ruby
      return run_desk(message: message) if %i[meta lookup report].include?(category)
```

Replace `run_guide` (currently `:222`) and `resolve_guide_chat` (currently `:237`):

```ruby
    def run_desk(message:)
      answer = resolve_desk_chat.ask(message).content
      chat.add_message(
        role: :assistant,
        content: {status: :done, message: answer}.to_json
      )
    rescue => e
      log_error("Desk failure", e)
      Sentry.capture_exception(e)
      chat.add_message(
        role: :assistant,
        content: {status: :done, message: DeskAgent::READ_FAILURE_REPLY}.to_json
      )
    end

    def resolve_desk_chat
      id = chat.children.status_open.where(agent: DeskAgent.name).ids.first
      id.present? ? DeskAgent.find(id) : DeskAgent.create_agent!(parent: chat)
    end
```

Also update the comment block above the route (currently `:78-82`) — replace the words "answered by GuideAgent" with "answered by DeskAgent".

- [ ] **Step 5: Sweep for any remaining `GuideAgent` references**

Run: `rg -n "GuideAgent|run_guide|resolve_guide_chat|guide_agent" app spec docs`
Expected: only matches in `docs/superpowers/plans/2026-06-20-guide-agent-read-lane.md` and `docs/superpowers/specs/2026-06-20-guide-agent-read-lane-design.md` (historical — leave them). `orchestrator_spec.rb` has no `GuideAgent` references today, but fix any that surface in `app/` or `spec/`.

- [ ] **Step 6: Write the failing fallback test**

Add to `spec/domains/assistant/services/orchestrator_spec.rb` (inside the top-level describe; create a context if none fits):

```ruby
describe "read-lane failure fallback" do
  let(:chat) { create(:assistant_chat) }

  it "replies with DeskAgent::READ_FAILURE_REPLY when a desk read raises" do
    allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:report)
    desk = instance_double(Assistant::DeskAgent)
    allow(Assistant::DeskAgent).to receive(:create_agent!).and_return(desk)
    allow(desk).to receive(:ask).and_raise(StandardError, "boom")

    described_class.new(chat: chat).call(message: "how's today going?")

    last = chat.messages.by(:assistant).last
    expect(JSON.parse(last.content)["message"]).to eq(Assistant::DeskAgent::READ_FAILURE_REPLY)
  end
end
```

- [ ] **Step 7: Run the fallback test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/services/orchestrator_spec.rb -e "READ_FAILURE_REPLY"`
Expected: FAIL — orchestrator still returns `PromptBuilder::META_REPLY` (or `NameError` if Step 4 not applied). Confirm Step 4's rescue now uses `DeskAgent::READ_FAILURE_REPLY`; rerun → PASS.

- [ ] **Step 8: Run the renamed + orchestrator suites**

Run: `with-rvm bundle exec rspec spec/domains/assistant/desk_agent_spec.rb spec/domains/assistant/services/orchestrator_spec.rb`
Expected: PASS. The VCR examples in `desk_agent_spec.rb` reuse the moved cassettes (matched on `[method uri]`; the prompt is unchanged in this task).

- [ ] **Step 9: Update ARCHITECTURE.md**

In `app/domains/assistant/ARCHITECTURE.md`, replace `GuideAgent` with `DeskAgent` wherever it names the read-lane agent. Keep all other text intact.

- [ ] **Step 10: Commit**

```bash
git add app/domains/assistant/services/desk_agent.rb app/domains/assistant/services/orchestrator.rb \
        spec/domains/assistant/desk_agent_spec.rb spec/cassettes/assistant/desk_agent \
        spec/domains/assistant/services/orchestrator_spec.rb app/domains/assistant/ARCHITECTURE.md
git commit -m "♻️ Rename GuideAgent to DeskAgent and fix read-lane error fallback"
```

---

### Task 5: Fix `DeskAgent` prompt — currency render, code formats, time anchor, report honesty (gaps #1-render, #2, #3-line, #5)

**Files:**
- Modify: `app/domains/assistant/services/desk_agent.rb` (the `instructions do ... end` heredoc)
- Test: `spec/domains/assistant/desk_agent_spec.rb`

**Interfaces:**
- Consumes: `OrdersSummaryToday#execute[:revenue]` (Task 1), `ListQueue#execute[:recorded_at]` (Task 2), `DeskAgent` class (Task 4).
- Produces: updated `DeskAgent.instructions` heredoc (no signature change).

- [ ] **Step 1: Edit the Lookups section — fix code-format examples (gap #2)**

In `desk_agent.rb`, in the `## Lookups (live data)` paragraph, replace the example-codes sentence:

```
        Use entity codes where available — customer `C9Q3X`, provider `P9N1Q`
        (no hyphen), session `Q8PZ8`, order `ONZW4`, catalog service `SVC-HRCT`,
        catalog product `PRD-GEL`, invoice `I…`. If a tool returns no match, say
        so plainly.
```

- [ ] **Step 2: Edit the Reports section — render formatted revenue (gap #1) and add the honesty rule (gap #5)**

In the full-report bullet template, change the Revenue bullet line to render the tool's pre-formatted string:

```
          - **Revenue** — {revenue from orders_summary_today} today as of HH:MM
```

Immediately after the four-bullet template (before the "Always write the literal phrase" line), add:

```
        If a metric's tool returned no data — or you did not call it — say that
        metric is unavailable. Never invent a number or a name you did not get
        from a tool.
```

- [ ] **Step 3: Add the time-anchor line (gap #3)**

In the `## Reports (live data)` section, right after the sentence about expressing durations in human-readable form, add:

```
        The read tools return a `recorded_at` timestamp (ISO-8601) — treat it as
        the current time. Use it for "as of HH:MM" and to judge the time-based
        concerns ("past 10:00 AM", "past noon").
```

- [ ] **Step 4: Add prompt-content regression assertions**

Add to `spec/domains/assistant/desk_agent_spec.rb` (these assert on the static instructions string — no VCR needed):

```ruby
describe "prompt content" do
  subject(:prompt) { described_class.instructions.call }

  it "uses hyphen-free entity code examples for non-catalog entities" do
    expect(prompt).to include("P9N1Q")
    expect(prompt).not_to include("P-ABC")
  end

  it "tells the model to treat recorded_at as the current time" do
    expect(prompt).to match(/recorded_at.*current time/m)
  end

  it "instructs honesty when a metric is missing" do
    expect(prompt).to match(/unavailable/i)
    expect(prompt).to match(/[Nn]ever invent a number/)
  end

  it "renders the tool's formatted revenue rather than a hardcoded dollar sign" do
    expect(prompt).to include("{revenue from orders_summary_today}")
    expect(prompt).not_to include("$X.XX")
  end
end
```

- [ ] **Step 5: Run the prompt-content tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/desk_agent_spec.rb -e "prompt content"`
Expected: PASS (all four examples). If any fail, adjust the heredoc wording to match the assertions.

- [ ] **Step 6: Record cassettes for the new live-report assertions**

Add two VCR-backed examples to `spec/domains/assistant/desk_agent_spec.rb`:

```ruby
it "renders revenue with the organization currency symbol in a full report",
  vcr: {cassette_name: "assistant/desk_agent/report_currency", match_requests_on: %i[method uri]} do
  create(:commerce_order).update_columns(status: "completed", total_cents: 125_00)
  desk = described_class.create_agent!(parent: chat)

  reply = desk.ask("how's today going?")

  expect(reply.content).to include(Money.new(125_00, "PHP").currency.symbol)
  expect(reply.content).not_to match(/\$\d/)
end
```

Record it against the live API (requires Mistral credentials):

Run: `RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/desk_agent_spec.rb -e "organization currency symbol"`
Expected: PASS, and a new cassette appears at `spec/cassettes/assistant/desk_agent/report_currency.yml`.

> If live credentials are unavailable in this environment, leave this example tagged `pending("needs cassette recording with live Mistral key")` and flag it in the task handoff rather than fabricating a cassette.

- [ ] **Step 7: Run the full DeskAgent suite**

Run: `with-rvm bundle exec rspec spec/domains/assistant/desk_agent_spec.rb`
Expected: PASS (pre-existing VCR cases still match on `[method uri]`; new cases pass against recorded cassettes).

- [ ] **Step 8: Run rubocop on the changed files**

Run: `with-rvm bundle exec rubocop app/domains/assistant/services/desk_agent.rb spec/domains/assistant/desk_agent_spec.rb`
Expected: no offenses (autocorrect with `-A` if any appear, then re-run).

- [ ] **Step 9: Commit**

```bash
git add app/domains/assistant/services/desk_agent.rb spec/domains/assistant/desk_agent_spec.rb spec/cassettes/assistant/desk_agent
git commit -m "💄 Fix DeskAgent prompt: currency render, code formats, time anchor, report honesty"
```

---

## Self-Review

**Spec coverage:**
- #1 currency — Task 1 (tool `revenue` key) + Task 5 Step 2 (prompt render) + Task 3 (concern wording). ✓
- #2 code formats — Task 5 Step 1. ✓
- #3 time anchor — Task 2 (`recorded_at` on ListQueue) + Task 5 Step 3 (prompt line). ✓
- #4 knowledge voice — Task 3. ✓
- #5 report reliability — Task 5 Step 2 (honesty rule). ✓
- #6 error fallback — Task 4 Steps 2/4/6 (`READ_FAILURE_REPLY`). ✓
- Rename — Task 4. ✓

**Placeholder scan:** No TBD/TODO; every code/edit step shows the exact content. The one conditional (Task 5 Step 6 cassette recording) gives an explicit fallback instruction rather than a placeholder.

**Type consistency:** `revenue` (String) defined in Task 1 is consumed by Task 5's `{revenue from orders_summary_today}` render token; `recorded_at` (String) defined in Task 2 is referenced by Task 5's time-anchor line; `DeskAgent` / `DeskAgent::READ_FAILURE_REPLY` defined in Task 4 are used consistently in Task 5 and the orchestrator. `run_desk`/`resolve_desk_chat` renamed consistently in Task 4.

## Notes / deferred (not in scope)

From the earlier gap analysis, intentionally NOT addressed here: `temperature 0.3` vs `0.0` (#7), orphaned `[!CAUTION]` concern types in `MarkdownAlerts` (#8), stale DispatchAgent SYNC note (#9), unbounded DeskAgent child-chat context growth (#10).

**Residual from #1:** `MarkdownAlerts::INSTRUCTIONS` (shared by DeskAgent and the DispatchAgent `:multi` half) still uses `$0 revenue past 10:00` as a `[!WARNING]` severity example (`markdown_alerts.rb:22`). The approved design scoped the currency fix to `OrdersSummaryToday`, the DeskAgent prompt, and the `PlatformKnowledge` concern wording — not `MarkdownAlerts`. It is a low-risk example phrase (the model's actual concern rules come from `PlatformKnowledge`), so it is left as-is. If you want full currency neutrality, neutralize that phrase (`$0 revenue` → `zero revenue`) in a follow-up — it touches the write lane too, so it warrants its own review.
