# DeskAgent Analytics & Investigation — Query Builder

**Date:** 2026-06-21
**Status:** Approved design (pre-implementation)
**Area:** `app/domains/assistant` (v3 read lane)

---

## Problem

`DeskAgent` is the read-only lane of the v3 assistant. It answers three kinds of
question today: **meta** (how the platform works), **lookup** (current state of a
single entity), and **report** (a fixed, today-scoped operational summary built
from four hardcoded tools — `list_queue`, `count_walk_ins_today`,
`count_new_customers_today`, `orders_summary_today`).

Staff cannot ask anything the four fixed tools don't already compute. There is no
way to vary the time range, rank or break down by a dimension, or investigate
specific records. We want DeskAgent to **investigate and provide analytics on
demand** across the core operational and commerce models — while staying strictly
read-only and never fabricating numbers.

## Goal

Add a single, safe, read-only **query-builder tool** (`analyze`) that lets the LLM
answer open-ended analytics and investigation questions over a whitelisted set of
models, by supplying a **structured query spec** that Ruby/SQL validates and
executes. The LLM never writes SQL and never computes numbers — it only narrates
what a tool returned.

### Concrete questions this must answer

- Time-ranged aggregates: "revenue this week", "walk-ins last month", "new
  customers in May".
- Rankings / breakdowns: "busiest provider this week", "top services by revenue",
  "orders by status", "busiest hours".
- Record-level investigation: "list Alice's sessions this month", "show unpaid
  invoices", "who served order O-XYZ".
- Financial analytics: revenue, invoices, cashier totals across Order / Invoice /
  Cashier.

## Non-goals

- No writes, confirmations, or actions (that stays in the dispatch/actor lanes).
- No bulk export of PII (raw email/phone/birth_date/address) — that remains
  reachable only through the existing single-entity `find_*` lookup tools.
- No arbitrary SQL or arbitrary association traversal from the LLM.
- No model change for the analytics lane — DeskAgent stays on DeepSeek v4 Pro.

---

## Decisions (locked)

| Decision | Choice |
|---|---|
| Tool shape | **One** safe query-builder tool, `analyze` |
| Aggregate vs records | One tool with a `mode: :aggregate \| :records` param |
| Relationships | **Whitelisted join paths** only (declared per model) |
| Filter columns | Whitelisted **and** index-backed (asserted against `schema.rb`) |
| Aggregates / groups | Whitelisted per model |
| Record projection | Whitelisted safe display fields, ~25-row cap, **no bulk PII** |
| Category routing | Rename `:report` → `:analytics` **outright** (no alias) |
| Queryable models | The **8 named models only** (joins reach others read-only) |
| Fixed report tools | **Kept** — still power the canonical "how's today going" report |
| Model for `analyze` | **DeepSeek v4 Pro** (unchanged DeskAgent model) |

### Queryable models (top-level)

`Customer::Record`, `Provider::Profile`, `Calendar::Event` (queue/sessions),
`Commerce::Order`, `Commerce::Invoice`, `Commerce::Cashier`, `Catalog::Product`,
`Catalog::Service`.

`OrderItem`, `InvoiceItem`, `Commission`, `Payment` are **not** top-level
queryable; they are reachable read-only only via declared join paths (e.g.
`Order → line_items.service`).

---

## Architecture

One new tool, backed by three small single-responsibility units. The LLM only
supplies a structured spec; all computation, scoping, and enforcement are in
Ruby/SQL.

```
DeskAgent (analytics lane, DeepSeek v4 Pro)
  └─ Assistant::Tools::Analyze       # RubyLLM::Tool — declares param schema, returns structured result
       ├─ Assistant::Analytics::Spec      # parse + validate LLM params against the registry (value object)
       ├─ Assistant::Analytics::Registry  # per-model whitelist: filters, groups, aggregates, joins, projection, date col
       └─ Assistant::Analytics::Query     # build read-only AR relation from a valid spec, execute, format
```

Responsibilities (SRP):

- **Registry** — pure data. Per model: filterable columns, groupable dimensions,
  aggregatable numeric columns, join paths, projection fields, default date column.
- **Spec** — validation. Turns raw LLM params into a validated value object or a
  structured error; rejects anything not in the registry.
- **Query** — execution. Builds `where/group/select/order/limit` + aggregate
  relations from a valid spec, runs them, formats output (money, durations).
- **Analyze** — plumbing. Declares the RubyLLM param schema, delegates to
  Spec → Query, returns the structured result or error to the LLM.

---

## The query spec

What the LLM fills in (via a `RubyLLM::Schema` nested params block so the shape is
typed and self-documenting):

```
analyze(
  model:      'Commerce::Order',          # whitelisted model only
  mode:       :aggregate | :records,      # aggregate buckets, or a capped record list
  aggregate:  'sum:total_cents',          # count | sum|avg|min|max:<whitelisted numeric col>  (mode: :aggregate)
  group_by:   'attendant',                # whitelisted dimension or join path; incl. day(...)/hour(...) buckets
  filters:    [{ col: 'status', op: 'eq', value: 'completed' }],  # cols whitelisted AND indexed
  date_range: 'this_week',                # named preset OR { from:, to: } ISO; applied to model's date col
  order_by:   'revenue desc',             # by aggregate alias or a groupable column
  limit:      25                          # capped server-side
)
```

### Modes

- `mode: :aggregate` → returns group buckets:
  `{ groups: [{ key:, count:, value: }, ...], recorded_at: }`, ~50-group cap.
- `mode: :records` → returns the model's whitelisted display projection, ~25-row
  cap: `{ records: [{...projection...}], truncated:, recorded_at: }`.

### Filter operators (whitelisted)

`eq`, `in`, `gt`, `lt`, `gte`, `lte`, `between`, `not_null`. (`ilike` only on
explicitly text-search-whitelisted columns; default off to keep filters index-backed.)

### Date ranges

Named presets resolved in `Time.zone`: `today`, `yesterday`, `this_week`,
`last_week`, `this_month`, `last_month`, `last_7_days`, `last_30_days`; or an
explicit `{ from:, to: }` ISO pair. Applied to the model's default date column
(`created_at`, or `starts_at` for `Calendar::Event`).

### Per-model registry sketch (illustrative, finalized in implementation)

| Model | Date col | Aggregatable | Group dims (incl. joins) | Filterable (indexed) | Projection (`:records`) |
|---|---|---|---|---|---|
| `Commerce::Order` | `created_at` | `count`, `sum/avg:total_cents`, `sum/avg:subtotal_cents` | `status`, `day`, `hour`, `attendant`, `customer`, `line_items.service`, `line_items.product` | `status`, `created_at`, `attendant_id`, `customer_id`, `cashier_id` | `code`, `receipt_number`, `status`, `total`, `customer_name`, `attendant_code`, `created_at`, `completed_at` |
| `Commerce::Invoice` | `created_at` | `count`, `sum:total_cents` | `status`, `direction`, `day`, `recipient` | `status`, `direction`, `created_at`, `recipient_*`, `cashier_id` | `code`, `receipt_number`, `status`, `direction`, `total`, `recipient_name` |
| `Commerce::Cashier` | `created_at` | `count` | `state`, `day` | `state`, `account_id`, `created_at` | `code`, `name`, `state`, `opening_cash`, `orders_total`, `invoices_total`, `opened_at` |
| `Calendar::Event` | `starts_at` | `count`, `avg:duration` | `status`, `day`, `hour`, `owner`(provider), `customer` | `status`, `starts_at`, `list_date`, `owner_id/type`, `customer_id/type` | `code`, `customer_name`, `provider_code`, `status`, `starts_at`, `duration` |
| `Customer::Record` | `created_at` | `count` | `day`, `patronage`(derived) | `created_at`, `email`(not_null), `msisdn`(not_null) | `code`, `full_name`, `patronage`, `created_at` |
| `Provider::Profile` | `created_at` | `count` | `status`, `day` | `status`, `created_at` | `code`, `full_name`, `status`, `availability` |
| `Catalog::Service` | `created_at` | `count` | `status`, `day` | `status`, `created_at` | `code`, `name`, `price`, `status` |
| `Catalog::Product` | `created_at` | `count` | `status`, `day` | `status`, `created_at` | `code`(sku), `name`, `price`, `status` |

> Notes: `patronage` is derived (identified vs anonymous) — implemented as a
> registry-defined SQL expression, not a raw column. Money columns (`*_cents`) are
> aggregated as integers and **formatted via `Money` + org currency** on output.
> `Customer::Record` projection never includes raw email/phone/birth_date.

---

## Safety guardrails

- **Read-only:** `Query` only builds `where/group/select/order/limit` + aggregate
  relations and read methods; it never calls a write/persist method. `Analyze` is
  `read? = true`, `write? = false`, and is exposed only through `read_tools`.
- **No raw SQL from the LLM:** every model, column, operator, aggregate, group,
  and join path is validated against the registry. Anything unknown →
  `{ error: :invalid_query, detail: "..." }` returned to the LLM (so it can
  self-correct), never executed.
- **Indexed filters only:** filterable columns are restricted to index-backed
  columns. An automated spec asserts every declared filter column has a backing
  index in `db/schema.rb`, so we cannot accidentally whitelist an unindexed column.
- **Multi-tenant isolation:** all 8 models are tenant-scoped (Apartment), so
  queries run automatically inside `Organization.current`'s schema. No cross-tenant
  reach.
- **Bounded output:** hard caps — ~25 records, ~50 groups; money formatted; any
  duration humanized ("2 min ago", not raw seconds).
- **No bulk PII:** `:records` projection excludes raw email/phone/birth_date/
  address. PII stays reachable only via the existing single-entity `find_*` tools.

---

## Routing changes (`:report` → `:analytics`)

- **`CategoryClassifier`** — rename `:report` → `:analytics` in `CATEGORIES` and
  the system prompt; broaden the description/examples to cover ranges, rankings,
  and record investigation (keep the canonical "how's today going" example).
- **`CentroidClassifier` / `CategoryCentroids`** — rename the `:report` centroid
  label to `:analytics` so the fast-path classifier stays consistent.
- **`Orchestrator#run_pipeline`** — `%i[meta lookup report]` → `%i[meta lookup
  analytics]`. Routing still flows to `run_desk`; analytics asides still do **not**
  close an open write dispatch (staff can ask mid-flow and resume).

No backward-compat alias for `:report` (clean rename; verified no external
references remain).

---

## DeskAgent changes

- **`ToolRegistry`** — add `analyze: Assistant::Tools::Analyze` to `TOOL_CLASSES`.
  Because `read_tools` selects by `read?`, DeskAgent gains `analyze` automatically;
  the `tools do ... end` block is unchanged.
- **Instructions** — rename the **Reports** section to **Analytics**. Keep the
  canonical "how's today going" full report powered by the four existing fixed
  tools (no format regression). Add an **Analytics** subsection documenting
  `analyze` for ranges / rankings / investigation, and reinforce: *never compute
  or invent a number — only narrate what a tool returned; on `invalid_query`,
  refine the spec or relay neutrally; for PII of a specific person use `find_*`.*

---

## Error handling

- **Validation failure** (unknown model/column/aggregate/op, unindexed filter,
  over-limit) → structured `{ error: :invalid_query, detail: }`. The LLM
  self-corrects or DeskAgent relays neutrally.
- **Runtime failure** → already caught by `Orchestrator#run_desk` →
  `DeskAgent::READ_FAILURE_REPLY`.

---

## Testing

**Unit (RSpec):**
- `Analytics::Registry` — whitelist shape; **index-assertion spec** (every
  declared filter column is index-backed in `schema.rb`).
- `Analytics::Spec` — rejects non-whitelisted model/column/aggregate/op; rejects
  unindexed filter; caps `limit`; resolves date presets; valid spec → value object.
- `Analytics::Query` — correct aggregates / groupings / join paths against
  factories; money formatting; row/group caps; `:records` vs `:aggregate` modes.
- `Tools::Analyze` — param plumbing; error passthrough; `read? == true`.

**Guard:**
- Unindexed-filter rejected; non-whitelisted model rejected; write methods never
  invoked; PII absent from `:records` projection.

**Classifier:**
- `:report` → `:analytics` rename (incl. centroids); representative analytics
  utterances route to `:analytics`.

**LLM / VCR (deepseek-tagged):**
- "revenue this week", "top services by revenue", "list Alice's sessions this
  month" — assert the analytics lane composes `analyze` and narrates tool output;
  assert the canonical daily report still uses the four fixed tools.

---

## Files touched (anticipated)

**New**
- `app/domains/assistant/services/analytics/registry.rb`
- `app/domains/assistant/services/analytics/spec.rb`
- `app/domains/assistant/services/analytics/query.rb`
- `app/domains/assistant/services/tools/analyze.rb`
- specs mirroring each.

**Modified**
- `app/domains/assistant/services/tool_registry.rb` (register `analyze`)
- `app/domains/assistant/services/desk_agent.rb` (Analytics section in instructions)
- `app/domains/assistant/services/category_classifier.rb` (`:report` → `:analytics`)
- `app/domains/assistant/services/centroid_classifier.rb` /
  `category_centroids.rb` (label rename)
- `app/domains/assistant/services/orchestrator.rb` (`run_pipeline` lane list)
- `app/domains/assistant/ARCHITECTURE.md` (document the analytics lane)

## Success criteria

1. Staff can ask time-ranged, ranking/breakdown, record-investigation, and
   financial questions across the 8 models and get correct, tool-sourced answers.
2. The query builder cannot write, cannot reach unindexed filters, cannot leak
   bulk PII, and cannot escape the tenant — all enforced by tests.
3. The canonical "how's today going" report is unchanged (no regression).
4. `:report` is fully replaced by `:analytics` with no dangling references.
