# v3 Report Intent Design

**Date:** 2026-05-21
**Branch:** `care-connect-v3-agent`
**Builds on:**
- v3 architecture (`docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`)
- Walk-in availability rule (`docs/superpowers/specs/2026-05-21-walk-in-availability-rule-design.md`)
- v3 lifecycle completion (`docs/superpowers/specs/2026-05-21-v3-lifecycle-completion-design.md`)

**Status:** Design

---

## Summary

Re-introduces a "report" / "status update" capability that v2 had (via the
deleted `Assistant::AI::Overview` module) but v3 dropped. Implementation
follows v3's atomic-tool ethos: three new read tools (`count_walk_ins_today`,
`count_new_customers_today`, `orders_summary_today`) plus the existing
`list_queue` are loaded for a new `:report` category. The LLM composes them
when staff asks "report", "status update", "how's today going", or scoped
questions like "how many walk-ins today?".

Pure additive. No write tools, no gate changes, no schema migrations. Net
tool count 11 → 14, category count 4 → 5.

---

## Motivation

Salon staff regularly want a quick operational snapshot: who's waiting,
how busy was today, how many new customers, what was the revenue. v2's
`Assistant::AI::Overview` covered all four buckets in one rigid response.
v3's atomic-tool ethos prefers composable read tools the LLM can call
selectively — same coverage when staff says "give me a report", scoped
narrower responses when they ask "what's our revenue?".

The four buckets directly mirror v2's Overview:

| v2 bucket | v3 tool |
|---|---|
| Waiting customers + wait times | `list_queue` (already exists) |
| Today's walk-in volume | `count_walk_ins_today` (NEW) |
| New customers today vs 7-day average | `count_new_customers_today` (NEW) |
| Orders summary + revenue | `orders_summary_today` (NEW) |

---

## Architecture

```
ChatAskJob (GoodJob)
     │
     ▼
Assistant::Orchestrator
     │
     ├── Negative + pending → "Okay, cancelled" (unchanged)
     ├── CategoryClassifier (Mistral)
     │     → :customer_ops | :session_ops | :report (NEW) | :multi | :out_of_scope
     ├── :out_of_scope → fixed refusal (unchanged)
     ├── :report → gate forced :closed, no confirm gate evaluation needed
     ├── Other categories → ConfirmGate.evaluate (unchanged)
     │
     ▼
Assistant::OrchestratorAgent (RubyLLM::Agent, DeepSeek v4 Pro)
     │
     ▼
Tool selection per category:
   :customer_ops  → unchanged
   :session_ops   → unchanged
   :report (NEW)  → [list_queue, count_walk_ins_today,
                     count_new_customers_today, orders_summary_today]
   :multi         → all 14 tools
```

Reports are pure reads. `gate` is always functionally `:closed` for the
`:report` category — no confirm-then-write protocol because nothing is
written. `SessionStore.pending?` is never set by a report turn (narrative
text doesn't trip `CONFIRM_REQUEST`).

---

## Components

### 1. New: `Assistant::Tools::CountWalkInsToday` (read)

```ruby
class Assistant::Tools::CountWalkInsToday < RubyLLM::Tool
  description "Count walk-in sessions started today. " \
              "Returns total + hourly breakdown."

  def self.read?  = true
  def self.write? = false

  def execute
    today_range = Time.zone.now.beginning_of_day..Time.zone.now
    events = Calendar::Event
               .where(status: [Calendar::Event.statuses[:in_session],
                                Calendar::Event.statuses[:occured]])
               .where(starts_at: today_range)

    hour_breakdown = events
      .group_by { |e| "#{e.starts_at.hour}-#{e.starts_at.hour + 1}" }
      .transform_values(&:count)

    {
      today: events.count,
      hour_breakdown: hour_breakdown,
      recorded_at: Time.current.iso8601
    }
  end
end
```

Counts events that *started* today (`:in_session` + `:occured` — both indicate
a session that began on this day, regardless of current state). `:upcoming`
events are excluded (they may never start). `:cancelled` excluded.

`hour_breakdown` is a sparse hash (only hours with ≥1 walk-in appear).
`today` is the total count. `recorded_at` lets the LLM mention freshness.

### 2. New: `Assistant::Tools::CountNewCustomersToday` (read)

```ruby
class Assistant::Tools::CountNewCustomersToday < RubyLLM::Tool
  description "Count customers created today vs 7-day rolling average. " \
              "Helps spot trends."

  def self.read?  = true
  def self.write? = false

  def execute
    today_range = Time.zone.now.beginning_of_day..Time.zone.now
    past_range  = 7.days.ago.beginning_of_day..1.day.ago.end_of_day

    today_count = Customer::Record.where(created_at: today_range).count
    past_total  = Customer::Record.where(created_at: past_range).count
    seven_day_avg = (past_total.to_f / 7).round(1)

    delta_pct = if seven_day_avg.zero?
                  0.0
                else
                  (((today_count - seven_day_avg) / seven_day_avg) * 100).round(1)
                end

    {
      today: today_count,
      seven_day_avg: seven_day_avg,
      delta_pct: delta_pct,
      recorded_at: Time.current.iso8601
    }
  end
end
```

Uses `Customer::Record.created_at` as the canonical creation timestamp.
`seven_day_avg` covers the 7 full days before today; `today` is the running
day. `delta_pct` is signed:
- `+150.0` = today is 150% above average
- `-29.8` = today is 29.8% below average
- `0.0` = exactly average, OR no historical baseline (divide-by-zero guard)

### 3. New: `Assistant::Tools::OrdersSummaryToday` (read)

```ruby
class Assistant::Tools::OrdersSummaryToday < RubyLLM::Tool
  description "Today's order count, completion rate, and revenue."

  def self.read?  = true
  def self.write? = false

  def execute
    today_range = Time.zone.now.beginning_of_day..Time.zone.now
    scope = Commerce::Order.where(created_at: today_range)
    completed_scope = scope.where(status: Commerce::Order.statuses[:completed])

    {
      count: scope.count,
      completed: completed_scope.count,
      revenue_cents: completed_scope.sum(:total_cents),
      currency: org_currency,
      recorded_at: Time.current.iso8601
    }
  end

  private

  def org_currency
    org = Organization.current
    return "PHP" unless org.respond_to?(:default_currency) && org.default_currency

    org.default_currency
  end
end
```

Revenue counts only `:completed` orders (in-progress orders haven't billed).
`currency` defaults to "PHP" when the org accessor is missing — the field
is always present in the payload for the LLM's narration.

### 4. `Assistant::CategoryClassifier` — add `:report`

```ruby
CATEGORIES = %i[customer_ops session_ops report multi out_of_scope].freeze

class Schema < RubyLLM::Schema
  string :category, enum: CATEGORIES.map(&:to_s)
end
```

`SYSTEM_PROMPT` gains a new bucket, placed before `:multi`:

```
Classify the user's request into ONE category:

- customer_ops:  Create / update / find customers.
                 Examples: "add John", "update Alice's phone", "find Bob"
- session_ops:   Walk-in sessions, queue, providers, services, finishing.
                 Examples: "walk-in John with Alice", "finish S-ABC",
                           "queue Carl", "who's waiting?"
- report:        Operational status, summary, "how's today going", stats,
                 daily report, dashboard. Read-only — never writes.
                 Examples: "report", "status update", "how's today going",
                           "give me today's stats", "summary"
- multi:         Spans both customer_ops AND session_ops AND/OR report.
                 Examples: "add John and queue him",
                           "create Bob and give me today's stats"
- out_of_scope:  Delete, payment capture, export, refund, anything else.

Return ONLY the category via structured output.
```

### 5. `Assistant::ToolRegistry` — register `:report` row

```ruby
CATEGORY_TOOLS = {
  customer_ops: %i[find_customer create_customer update_customer],
  session_ops:  %i[find_customer find_provider find_service list_queue
                   list_available_providers find_active_session
                   queue_customer start_queued_session finish_session],
  report:       %i[list_queue count_walk_ins_today count_new_customers_today
                   orders_summary_today],
  multi:        %i[find_customer create_customer update_customer
                   find_provider find_service list_queue list_available_providers
                   find_active_session
                   queue_customer start_queued_session finish_session
                   count_walk_ins_today count_new_customers_today
                   orders_summary_today],
  out_of_scope: []
}.freeze

TOOL_CLASSES = {
  # ... existing 11 ...
  count_walk_ins_today:        Assistant::Tools::CountWalkInsToday,
  count_new_customers_today:   Assistant::Tools::CountNewCustomersToday,
  orders_summary_today:        Assistant::Tools::OrdersSummaryToday
}.freeze
```

`ToolRegistry.for(category: :report, gate: anything)` returns the 4 read
tools. Gate state is irrelevant for `:report` because all four are reads —
the gate filter `gate == :open ? classes : classes.select(&:read?)` returns
the same list either way.

### 6. `Assistant::PromptBuilder::BASE_PROMPT` — append Reports section

After the Session lifecycle section, append:

```
Reports / status:
- When staff asks for a "report", "status update", "summary", or "how's
  today going", classify as :report and call the report tools.
- For a FULL report, call all four read tools (in any order is fine):
    list_queue
    count_walk_ins_today
    count_new_customers_today
    orders_summary_today
  Then narrate the results in 3–5 lines: waiting + walk-ins + new customers
  trend + revenue. Use the codes (C-XYZ, P-ABC) where relevant.
- For SCOPED questions (e.g. "how many walk-ins today?", "what's our
  revenue?"), call only the relevant tool, narrate the single answer
  concisely.
- Reports are READ-ONLY. There's no confirm/yes/no step — answer
  immediately from the tool results.
- Mention "as of HH:MM" in the narration if the staff might wonder how
  fresh the data is.
```

### 7. `Assistant::Orchestrator#call` — skip gate eval for `:report`

```ruby
def call(chat:, message:)
  # ... negative + out_of_scope short-circuits unchanged ...

  category = resolve_category(chat, message)
  if category == :out_of_scope
    SessionStore.clear_pending(chat)
    return Broadcaster.push(chat, PromptBuilder::OUT_OF_SCOPE_REPLY)
  end

  gate = if category == :report
           :closed       # reports are read-only; gate evaluation is unnecessary
         else
           ConfirmGate.evaluate(chat, message)
         end

  # ... rest unchanged ...
end
```

Defensive optimization — `:report` category has no write tools to gate, so
the gate is functionally `:closed` regardless. Skipping the regex evaluation
saves a few microseconds per turn and makes the intent explicit.

---

## Data flow examples

### Full report

```
Staff: "give me today's report"
Gate → :closed (forced, :report category)
Classifier → :report
Tools loaded → [list_queue, count_walk_ins_today,
                count_new_customers_today, orders_summary_today]

LLM emits all 4 tool_use blocks in one response:
  → list_queue                       → { queue: [{customer_code: C-X, ...}, ...], total_waiting: 3 }
  → count_walk_ins_today              → { today: 12, hour_breakdown: {"10-11": 4, "11-12": 5, "12-13": 3}, recorded_at: ... }
  → count_new_customers_today         → { today: 4, seven_day_avg: 5.7, delta_pct: -29.8, recorded_at: ... }
  → orders_summary_today              → { count: 8, completed: 6, revenue_cents: 124500, currency: "PHP", recorded_at: ... }

LLM → "As of 14:30: 3 customers waiting (longest: Carl, 15min).
       12 walk-ins today, busiest 11–12 with 5. 4 new customers (-30%
       vs 7-day average). 8 orders, 6 completed, ₱1,245.00 in revenue."

SessionStore: clear_pending (no write fired, no confirm requested)
```

### Scoped query

```
Staff: "how many walk-ins today?"
Gate → :closed
Classifier → :report
Tools loaded → [list_queue, count_walk_ins_today,
                count_new_customers_today, orders_summary_today]

LLM emits only the relevant tool:
  → count_walk_ins_today  → { today: 12, hour_breakdown: {...}, recorded_at: "..." }

LLM → "12 walk-ins today so far, busiest 11–12 with 5 sessions."

SessionStore: clear_pending
```

---

## Testing strategy

### Unit specs (new, no LLM)

| Spec | Examples |
|---|---|
| `spec/domains/assistant/tools/count_walk_ins_today_spec.rb` | metadata; zero today; one in current hour; `:in_session` + `:occured` both counted; `:upcoming` NOT counted; yesterday's events NOT counted (timezone boundary) |
| `spec/domains/assistant/tools/count_new_customers_today_spec.rb` | metadata; zero today + zero past = `delta_pct: 0.0`; today=5 + past avg=2 → `delta_pct: +150.0`; today=0 + past avg=5 → negative delta; `seven_day_avg` rounds to 1 decimal; customers older than 8 days NOT in baseline |
| `spec/domains/assistant/tools/orders_summary_today_spec.rb` | metadata; zero orders today; mixed statuses (revenue only from `:completed`); revenue sums `total_cents`; currency defaults to "PHP" when `Organization.current` has no `default_currency` |

### Unit specs (updates)

| Spec | Changes |
|---|---|
| `spec/domains/assistant/tool_registry_spec.rb` | Add `context "category :report"` block (4 tools regardless of gate). Update any total-tool-count assertions (11 → 14 in `TOOL_CLASSES`). |
| `spec/domains/assistant/category_classifier_spec.rb` | Add 4-5 `:report` classification examples ("report", "status update", "how's today going", "give me today's stats", "summary"). Each tagged `:mistral`, new cassettes. |
| `spec/domains/assistant/prompt_builder_spec.rb` | Add 3 assertions: `BASE_PROMPT` contains `count_walk_ins_today`, `count_new_customers_today`, `orders_summary_today`. |
| `spec/domains/assistant/orchestrator_spec.rb` | (Optional) 1 example asserting `:report` category bypasses `ConfirmGate.evaluate` — gate stays `:closed`. May be redundant with the e2e; skip if it would add a cassette for marginal value. |

### E2E spec — append to `spec/domains/assistant/orchestrator_flows_spec.rb`

Two new examples:

1. **Full report** — staff says "give me today's report"; LLM calls all 4 tools in one turn; reply mentions waiting/walk-ins/new customers/revenue.
2. **Scoped query** — staff says "how many walk-ins today?"; LLM calls only `count_walk_ins_today`; reply mentions the count + hour breakdown.

### Cassettes — new

| Cassette | Records |
|---|---|
| `spec/cassettes/assistant/category_classifier/report_*.yml` | 4-5 small Mistral cassettes (one per "report" phrasing in the classifier spec) |
| `spec/cassettes/features/assistant/v3_report_full.yml` | E2E: Mistral classifies `:report` + DeepSeek calls all 4 tools + narrates |
| `spec/cassettes/features/assistant/v3_report_scoped_walkins.yml` | E2E: Mistral `:report` + DeepSeek calls only count_walk_ins_today + narrates |

### Coverage matrix

| Concern | Where covered |
|---|---|
| Each new tool happy path | 3 new tool specs |
| Each new tool edge cases (zero/timezone/statuses) | 3 new tool specs |
| Divide-by-zero in count_new_customers_today | tool spec |
| Revenue only from :completed orders | orders_summary_today spec |
| `:report` category routing (Mistral) | category_classifier spec |
| `:report` tool inventory (4 reads) | ToolRegistry spec |
| BASE_PROMPT teaches the report flow | prompt_builder spec |
| `:report` skips gate eval | (optional) orchestrator_spec |
| Full report e2e narration (all 4 tools called) | feature spec |
| Scoped query e2e narration (single tool called) | feature spec |

---

## What this design does NOT change

- Existing 11 tools, their specs, their cassettes — untouched.
- v3 categories `:customer_ops`, `:session_ops`, `:multi`, `:out_of_scope` and their tool lists — untouched.
- `ConfirmGate`, `SessionStore`, `Broadcaster`, `CategoryClassifier`'s structure (just adds a category) — untouched.
- Session lifecycle (queue → start_queued → finish) — untouched.
- No DB migrations, no new domain models.
- No new audit code — the 3 tools are read-only and don't trigger Audited/PublicActivity.

---

## Open items for the implementation plan

1. **`Organization.current.default_currency` accessor.** Verify the actual attribute name. May be `currency`, `currency_code`, or `default_currency`. The tool's `org_currency` helper falls back to "PHP" defensively but the spec asserts the real value when the accessor is present. Check `Organization` model during impl.

2. **`Time.zone` configuration.** All three tools use `Time.zone.now.beginning_of_day`. Confirm `config.time_zone` is set sensibly (likely `"Asia/Manila"` for a PH-based salon SaaS) so today's boundary is local-midnight, not UTC-midnight. If not configured, today may roll over at the wrong hour.

3. **DeepSeek may emit multiple report tools in parallel or sequence.** Multi-tool turns work in v3 (queue+start chain proves it), but the report case is more tools (up to 4). If the first cassette recording shows the LLM emitting just one tool and stopping, tighten BASE_PROMPT with "for a full report, you MUST call all four tools in one response." Re-record.

4. **Mistral classification fragility.** "Report" / "status update" overlaps semantically with both `:session_ops` ("who's waiting?" is queue-status-ish) and `:multi` (asking about cross-domain metrics). The classifier prompt's examples should be specific enough to disambiguate. If a phrasing keeps misclassifying during cassette recording, add it as an example in the SYSTEM_PROMPT.

5. **`Commerce::Order#total_cents`** verification. The tool sums `total_cents`. Confirm this is the canonical field; if it's `total_amount_cents` or computed via Money-rails, adapt.

6. **`groupdate` dependency check.** The original sketched query used `group_by_day` from the groupdate gem. The actual implementation does its own range bucketing (`Customer::Record.where(created_at: range).count`) — no gem needed. Verified to keep this implementation gem-free.

---

## Migration / sequence

1. **Add `Assistant::Tools::CountWalkInsToday`** + spec. Pure additive.
2. **Add `Assistant::Tools::CountNewCustomersToday`** + spec.
3. **Add `Assistant::Tools::OrdersSummaryToday`** + spec.
4. **Update `Assistant::CategoryClassifier`** + spec (add `:report` enum value + system prompt examples + re-record 4-5 small Mistral cassettes).
5. **Update `Assistant::ToolRegistry`** + spec (add `:report` row + the 3 new tools to `TOOL_CLASSES` + add to `:multi`).
6. **Update `Assistant::PromptBuilder::BASE_PROMPT`** + spec (append Reports section).
7. **Update `Assistant::Orchestrator#call`** to skip gate eval for `:report`.
8. **Add 2 e2e examples** in `orchestrator_flows_spec.rb` + record 2 cassettes.
9. **Doc updates** — `ARCHITECTURE.md` (tool inventory 11→14, category 4→5), `CLAUDE.md` (AI Agents bullet), ADR 0014 (appendix entry).

Each step is a self-contained commit. Suite stays green at each commit boundary.

---

## See also

- v3 design: `docs/superpowers/specs/2026-05-20-care-connect-v3-design.md`
- Walk-in availability: `docs/superpowers/specs/2026-05-21-walk-in-availability-rule-design.md`
- v3 lifecycle completion: `docs/superpowers/specs/2026-05-21-v3-lifecycle-completion-design.md`
- v2 Overview design (predecessor, deleted in Phase 9): `docs/superpowers/specs/2026-05-17-care-connect-v2-daily-overview-design.md`
- ADR 0014: `docs/adr/0014-llm-orchestrator-architecture.md`
- E2E flow spec: `spec/domains/assistant/orchestrator_flows_spec.rb`
