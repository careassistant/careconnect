# Care Connect v2 — Daily Overview / `:overview` Intent (Design)

**Date:** 2026-05-17
**Status:** Draft (awaiting review)
**Scope:** Add a new staff-facing chat intent that returns an operational dashboard snapshot for the day.

---

## Problem

After Phase 9, the v2 stack supports 9 task intents (`create_customer`, `walk_in_session`, etc.). What it doesn't offer is a "how's today going?" — a single message that surfaces wait times, walk-in volume, new customer trends, and order totals. Staff currently have to navigate UI panels or stitch together multiple chat queries.

This spec adds a new `:overview` intent that produces a concise narrative summary backed by deterministic AR queries.

## Decisions locked in brainstorming

1. **Trigger: a new `:overview` intent** through `Assistant::AI::IntentClassifier`. Phrases like "how's today going?", "show today's summary", "what's the queue" classify as `:overview`.
2. **Architecture: Router-level short-circuit** (same pattern as `:out_of_scope`). NOT a `TASK_MAP` agent. Read-only by construction — no `SessionStore` writes, no state preservation gymnastics.
3. **Scope: today only**, fixed unfiltered overview. No parameterization (no "orders for John today", no date ranges). YAGNI for v1.
4. **Content: structured + LLM narration.** Deterministic AR queries produce a fixed-shape data hash; the LLM re-narrates the numbers with an anomaly-aware prompt. Numbers come from Ruby, prose comes from the LLM.
5. **Comparison baseline for new customers: rolling 7-day daily average** (last 7 days total / 7).
6. **Failure recovery: deterministic fallback.** Any LLM error → render a plain Ruby template from the same data hash. User always sees *something*.

## Architecture

```
User: "how's today going?"
         │
         ▼
ChatAskJob (unchanged)
         │
         ▼
Assistant::AI::Router → IntentClassifier (Mistral Small) → { intent: :overview }
         │
         ▼ (short-circuit, like :out_of_scope)
Assistant::AI::Overview.report(chat)
         │       ┌── collect_data(chat) → Hash   (deterministic AR queries)
         │       └── narrate(data) → String      (LLM via with_schema + fallback)
         ▼
Broadcaster.assistant(chat, narrative)
         │
         ▼
User sees the narrative
ai_session: unchanged
```

### Layer boundaries

| Layer | Responsibility | LLM? |
|---|---|---|
| `Overview.collect_data(chat)` | AR queries → fixed-shape hash | No |
| `Overview.narrate(data)` | Hash → narrative string (with fallback) | Yes (Mistral Small) |
| `Overview.report(chat)` | `narrate(collect_data(chat))` | Indirectly |

The data layer cannot hallucinate — every number is a real query result. The narration layer cannot invent numbers — the system prompt forbids paraphrasing counts, and the deterministic fallback bypasses the LLM entirely if anything goes wrong.

## File layout

### New file

`app/domains/assistant/ai_agents/assistant/ai/overview.rb` — module with `.report`, `.collect_data`, `.narrate`, and supporting query methods.

### Modified files

| Path | Change |
|---|---|
| `app/domains/assistant/ai_agents/assistant/ai/intent_classifier.rb` | Add `:overview` to `INTENTS`. Add intent-semantics line to `SYSTEM_PROMPT`. |
| `app/domains/assistant/ai_agents/assistant/ai/router.rb` | Add `when :overview` branch in `dispatch`: `Broadcaster.assistant(@chat, Overview.report(@chat))`. |

### New test files

| Path | Covers |
|---|---|
| `spec/ai_agents/assistant/ai/overview_spec.rb` | `collect_data` (5 examples, real AR), `narrate` (3 examples — 2 unit + 1 VCR), `report` integration |

### Modified test files

| Path | Change |
|---|---|
| `spec/ai_agents/assistant/ai/router_spec.rb` | +1 example for `:overview` dispatch (asserts `ai_session` preserved) |

### New VCR cassettes

| Path | Recorded inline |
|---|---|
| `spec/cassettes/assistant/ai/overview/narrate_busy_day.yml` | One cassette covering a realistic non-trivial dataset (3 waiting, 28m longest wait, 5 new today, 12 orders) |

## `Overview.collect_data` — the data hash

```ruby
def self.collect_data(_chat)
  {
    date:             Time.zone.today.iso8601,
    waiting:          waiting_block,
    walk_ins_today:   walk_ins_block,
    new_customers:    new_customers_block,
    orders:           orders_block
  }
end
```

### Waiting block — queue snapshot

```ruby
def self.waiting_block
  events = Calendar::Event.where(status: :upcoming).order(:starts_at)
  customers = events.map do |e|
    waited = ((Time.zone.now - (e.starts_at || e.created_at)) / 60).to_i
    {
      code:                e.customer_code,
      name:                e.customer_full_name,
      waiting_for_minutes: waited
    }
  end
  {
    count:                customers.size,
    longest_wait_minutes: customers.first&.dig(:waiting_for_minutes) || 0,
    customers:            customers
  }
end
```

`Calendar::Event` exposes `customer_code` and `customer_full_name` (audited in Plan 1). The `:upcoming` status enum value is the queued/checked-in state per the Plan 1 audit.

### Walk-ins block — today's walk-in volume

```ruby
def self.walk_ins_block
  Calendar::Event
    .where(created_at: Time.zone.now.all_day)
    .where(status: [:in_session, :occured])
    .count
end
```

Pragmatic definition: any event created today that progressed past queue (i.e. actually had a session). Excludes cancelled and still-queued.

### New customers block — today vs 7-day daily average

```ruby
def self.new_customers_block
  today   = Customer::Record.where(created_at: Time.zone.now.all_day).count
  last_7d = Customer::Record.where(
    created_at: 7.days.ago.beginning_of_day..1.day.ago.end_of_day
  ).count

  {
    today:           today,
    last_7_days_avg: (last_7d / 7.0).round(1)
  }
end
```

### Orders block — today's orders summary

```ruby
def self.orders_block
  today   = Commerce::Order.where(created_at: Time.zone.now.all_day)
  by_stat = today.group(:status).count
  total   = today.joins(:line_items).sum(
    "commerce_order_items.unit_price_cents * commerce_order_items.unit_qty"
  )

  {
    today_count:         today.count,
    by_status:           by_stat,
    total_revenue_cents: total
  }
end
```

Money-rails persists `unit_price_cents`. The narration layer formats as pesos.

### Example output

```json
{
  "date": "2026-05-17",
  "waiting": {
    "count": 3,
    "longest_wait_minutes": 28,
    "customers": [
      {"code": "C-JDC", "name": "Juan Dela Cruz", "waiting_for_minutes": 28},
      {"code": "C-MRA", "name": "Maria Santos",   "waiting_for_minutes": 12},
      {"code": "C-PED", "name": "Pedro Reyes",    "waiting_for_minutes": 5}
    ]
  },
  "walk_ins_today": 7,
  "new_customers": {"today": 5, "last_7_days_avg": 3.2},
  "orders": {
    "today_count": 12,
    "by_status": {"in_progress": 3, "checking_out": 2, "completed": 7},
    "total_revenue_cents": 4250000
  }
}
```

## `Overview.narrate` — LLM layer

```ruby
class NarrativeSchema < RubyLLM::Schema
  string :narrative,
    description: "3-5 sentence operational summary written for a busy salon manager. Plain text, no markdown.",
    required: true
end

SYSTEM_PROMPT = <<~PROMPT.freeze
  You are summarizing a salon's daily operations for a busy manager who is
  glancing at their chat. The user just asked "how's today going?" and you
  receive an exact data snapshot below.

  Write a 3-5 sentence summary that:
    1. States the headline numbers VERBATIM. Do not paraphrase counts.
       "5 new customers" not "a handful". "₱42,500 in orders" not "around
       forty thousand".
    2. Flags anything notable:
       - Wait times over 20 minutes
       - Today's new customers above or below the 7-day average by >50%
       - Empty queue or zero orders today
       - High in_progress order count (>5) suggesting busy floor
    3. Uses an informational tone. No greetings, no closing pleasantries.
       No emoji. No markdown. Plain text only.
    4. Mentions monetary totals in pesos (₱) — convert the cents value
       provided.

  If the data is essentially zero (no waiting, no walk-ins, no orders),
  say so in one sentence.

  Output JSON with a single key "narrative" whose value is the summary.
PROMPT

def self.narrate(data)
  chat = RubyLLM.chat(
    model: "mistral-small-latest",
    provider: :mistral,
    assume_model_exists: true
  )
  chat.add_message(role: :system, content: SYSTEM_PROMPT)
  raw    = chat.with_schema(NarrativeSchema).ask("Data: #{data.to_json}").content
  parsed = raw.is_a?(String) ? JSON.parse(raw) : raw

  parsed["narrative"].presence || data_fallback(data)
rescue JSON::ParserError, StandardError
  data_fallback(data)
end
```

### Deterministic fallback

```ruby
def self.data_fallback(data)
  pesos   = (data[:orders][:total_revenue_cents].to_i / 100.0)
  longest = data[:waiting][:longest_wait_minutes]

  [
    "Today (#{data[:date]}):",
    "  • Waiting: #{data[:waiting][:count]} (longest #{longest}m)",
    "  • Walk-ins today: #{data[:walk_ins_today]}",
    "  • New customers: #{data[:new_customers][:today]} today vs " \
      "#{data[:new_customers][:last_7_days_avg]}/day last 7 days avg",
    "  • Orders: #{data[:orders][:today_count]} today (₱#{format('%.2f', pesos)})"
  ].join("\n")
end
```

### Example outputs

**LLM happy path:**
> 3 customers waiting — Juan Dela Cruz has been there 28 minutes, which is on the high side. 7 walk-ins so far, 5 new customers today (above your 3.2/day weekly average). 12 orders today totalling ₱42,500, with 3 still in progress.

**Fallback (LLM unreachable or malformed response):**
```
Today (2026-05-17):
  • Waiting: 3 (longest 28m)
  • Walk-ins today: 7
  • New customers: 5 today vs 3.2/day last 7 days avg
  • Orders: 12 today (₱42,500.00)
```

## `Overview.report` — public entry point

```ruby
def self.report(chat)
  narrate(collect_data(chat))
end
```

One-liner. The Router calls this; the result is broadcast.

## IntentClassifier changes

```ruby
INTENTS = %i[
  create_customer update_customer find_customer
  queue_customer  walk_in_session finish_session
  add_order       remove_order    issue_invoice
  overview                                            # ← new
  out_of_scope
].freeze
```

In `SYSTEM_PROMPT`, after the existing intent-semantics block:

```text
  - overview: a request for a daily operational summary or dashboard
    snapshot. Phrases like "how's today going", "show today's summary",
    "what's the queue", "daily overview", "what's happening today" all
    classify as overview.
```

## Router changes

In `Router#dispatch`, insert above the existing `:out_of_scope` case:

```ruby
when :overview
  Broadcaster.assistant(@chat, Overview.report(@chat))
```

`Router::TASK_MAP` is unchanged. The 9 task intents stay; `:overview` is a short-circuit, not an agent.

## Testing strategy

### `collect_data` — pure AR

5 examples, no mocks beyond passing `double` for the chat (unused by the method):

1. Counts waiting customers and their wait times
2. Counts today's walk-ins (`:in_session` or `:occured`, today)
3. Compares today's new customers to the last-7-day average
4. Summarises today's orders by status and total cents
5. Returns zero-shaped data when there's no activity

Real factories, real DB, tenant-scoped.

### `narrate` — unit + VCR

3 examples:

1. Returns the LLM-provided narrative when parsing succeeds (chat stubbed)
2. Falls back to the deterministic template on JSON parse failure (chat stubbed)
3. Narrates real data (VCR cassette `narrate_busy_day`, asserts verbatim numbers like "3", "28", "5", "12" appear and forbidden paraphrases like "handful", "around", "approximately" do not)

### `report` — implicit via `Router` spec

The Router integration example (below) exercises the full path with `Overview.report` stubbed.

### Router integration

1 new example in `router_spec.rb`:

```ruby
describe "#route — overview" do
  before do
    allow(Assistant::AI::IntentClassifier).to receive(:classify).and_return(intent: :overview)
    allow(Assistant::AI::Overview).to receive(:report).and_return("Today: nothing yet.")
  end

  it "broadcasts the Overview report without touching ai_session" do
    chat.update!(ai_session: { "active_agent" => "walk_in_session", "agent_state" => { "state" => "confirming" } })

    expect(Assistant::AI::Broadcaster).to receive(:assistant).with(chat, "Today: nothing yet.")
    described_class.new(chat).route("how's today going?")

    expect(chat.reload.ai_session["active_agent"]).to eq("walk_in_session")
  end
end
```

The crucial assertion is the last line — `:overview` does NOT clear an in-flight `active_agent` mid-flow. A user mid-walk-in can ask for the overview and still complete their confirmation.

### Cassette policy

Cassette recorded inline by the implementation subagent (per the authority granted earlier in this branch). The single cassette `narrate_busy_day.yml` covers a non-trivial dataset that exercises every numeric field. Re-record manually if Mistral prompts drift.

## Success criteria

| Criterion | Where covered |
|---|---|
| `:overview` is a routable intent | IntentClassifier `INTENTS` + spec |
| Report contains today's waiting customers + longest wait | `collect_data` spec example 1 |
| Report contains today's walk-in count | `collect_data` spec example 2 |
| Report shows today vs 7-day average for new customers | `collect_data` spec example 3 |
| Report shows order count, status breakdown, total revenue | `collect_data` spec example 4 |
| LLM narration uses verbatim numbers, no paraphrasing | `narrate` VCR spec |
| LLM failures fall back to deterministic template | `narrate` parse-error spec |
| `:overview` does NOT clear `ai_session.active_agent` | Router integration spec |

## Out of scope for v1

- Filtering by provider, customer, or date range
- Composable sub-intents (`:waiting_list`, `:orders_today` as separate reports)
- Per-customer wait-time alerts as separate notifications
- Email / push summary
- Caching the report — every request hits the DB. Acceptable for staff-facing read volume.

## Open questions / risks

| Item | Notes |
|---|---|
| LLM cost per overview request | ~1 Mistral Small call per request. Acceptable for explicit "how's today" requests; would become expensive if the front-end auto-polls. Don't auto-poll. |
| Wait time accuracy | Uses `event.starts_at || event.created_at`. v1's `Calendar::Event#waiting_since` may be more accurate — if so, use it instead in the implementation task. |
| "Walk-in" definition | Pragmatic: any event today that left the queue. If product wants stricter (e.g. only events created via `enqueue_and_start!` not `enqueue!` → started), the implementation task tightens the query. |
| Revenue join shape | Specifies the exact column names (`commerce_order_items.unit_price_cents`, `unit_qty`). The implementation task verifies these against the schema before writing the SQL. |
