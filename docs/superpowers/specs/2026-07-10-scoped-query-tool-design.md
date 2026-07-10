# Scoped `Query` Tool for ReAct Agents — Design

**Date:** 2026-07-10
**Status:** Approved
**Branch:** `re_act-wiring-it-up`

## Problem

ReAct specialist agents can only answer point lookups. SessionAgent's read surface is
`find_active_session(customer_code:)` (one customer at a time) and `list_queue` (waiting
customers only). Broadcast questions have no tool, so the model hallucinates:

```
[85] SessionAgent → tool_call find_active_session {"customer_code"=>"ALL"}
[86] tool → "no customer found for code 'ALL'"
[87] SessionAgent → "There are no customers currently in an in-progress session."
```

The answer was wrong — the agent never had a way to list in-progress sessions.

## Goal

A reusable, read-only, records-listing tool that any ReAct agent can adopt **scoped to the
models relevant to its lane**, backed by the tool's **own registry inside the ReAct
domain**. The registry is seeded with `sessions`, `customers`, `providers`, and `orders`.
First wired consumer: SessionAgent, scoped to `sessions` only.

Non-goals:
- Aggregates/metrics/group_by — that stays AnalyticsAgent's lane via `Tools::Analyze`. Since
  written, `Tools::Analyze` was rebuilt as `ReAct`'s own in-domain aggregation twin — no
  longer an `Assistant::Analytics` delegator — per
  docs/superpowers/specs/2026-07-10-react-analyze-aggregation-tool-design.md.
- Any use of `Assistant::Analytics` classes (`Registry`, `Spec`, `Query`). The Query tool
  is fully self-contained in `ReAct`; the Assistant domain is untouched.
- Write access, new agents, wiring the customers/providers/orders scopes into any agent
  (those entries exist for adoption; each agent opts in later with its own scope).

## Design

### 1. Components (all new, colocated with the tool)

```
app/domains/re_act/agents/tools/query.rb             ReAct::Tools::Query     (the tool)
app/domains/re_act/agents/tools/query/registry.rb    ReAct::Tools::Query::Registry
app/domains/re_act/agents/tools/query/resolvers.rb   ReAct::Tools::Query::Resolvers
app/domains/re_act/agents/tools/query/spec.rb        ReAct::Tools::Query::Spec
app/domains/re_act/agents/tools/query/runner.rb      ReAct::Tools::Query::Runner
```

- **Registry** — pure data, per-model whitelist. No execution, no `Assistant::Analytics`
  reference. Frozen constant.
- **Resolvers** — person reference (name or #-code) → internal id array, mirroring the
  `find_customer`/`find_provider` resolution (hybrid name search ∪ code lookup).
- **Spec** — validates raw LLM params against a registry entry; produces a query value
  object or a structured error. Its only DB access is the `resolve_id` lookup behind
  `:id` filters.
- **Runner** — executes a validated query as a read-only AR relation; never persists.
- **Query (tool)** — LLM surface: auto-generated description, per-agent model whitelist,
  CSV rendering.

### 2. `ReAct::Tools::Query::Registry`

Per-model entry (records-listing needs only, deliberately smaller than the analytics
registry — no aggregates/groups/money). Seeded with four models:

```ruby
MODELS = {
  "sessions" => {
    model: Calendar::Event,
    date_column: :starts_at,
    columns: %w[code customer_name provider_code status starts_at duration],
    # Default scope, ALWAYS applied by the Runner: only customer-bearing
    # events with known owner types. Keeps provider-owned AND generic-line
    # (Organization-owned) queue sessions visible while excluding provider
    # blocking/late-marker events and any exotic owner type.
    scope: lambda { |rel|
      rel.where(owner_type: ["Provider::Profile", "Organization"])
        .where.not(customer_id: nil)
    },
    # Polymorphic associations — preload (not includes/eager_load) so the
    # projection's e.customer_full_name / e.pro_code don't N+1 per row.
    preload: %i[customer owner],
    filters: {
      "status" => {column: :status, kind: :enum},
      "starts_at" => {column: :starts_at, kind: :date},
      "list_date" => {column: :list_date, kind: :date},
      "provider" => {
        kind: :id,
        columns: %i[owner_type owner_id], # for the index guard
        resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
        conditions: ->(ids) { {owner_type: "Provider::Profile", owner_id: ids} },
        not_found: "no provider found matching '%s'"
      },
      "customer" => {
        kind: :id,
        columns: %i[customer_type customer_id],
        resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
        conditions: ->(ids) { {customer_type: "Customer::Record", customer_id: ids} },
        not_found: "no customer found matching '%s'"
      }
    },
    projection: lambda { |e|
      {
        code: e.hashid,
        customer_name: e.customer_full_name,
        provider_code: e.pro_code,
        status: e.status,
        starts_at: e.starts_at.iso8601,
        duration: e.duration
      }
    }
  },
  "customers" => {
    model: Customer::Record,
    date_column: :created_at,
    columns: %w[code full_name patronage created_at],
    # Same visibility rule as Resolvers.customer_ids: identified customers
    # plus today's anonymous walk-ins.
    scope: ->(rel) { rel.identified.or(rel.anonymous.today) },
    filters: {
      "created_at" => {column: :created_at, kind: :date},
      "customer" => {
        kind: :id, # name OR #-code, resolved to ids (hybrid search ∪ code lookup)
        columns: %i[id],
        resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
        conditions: ->(ids) { {id: ids} },
        not_found: "no customer found matching '%s'"
      }
    },
    projection: lambda { |c|
      {
        code: c.code,
        full_name: c.full_name,
        patronage: c.patronage,
        created_at: c.created_at.iso8601
      }
    }
  },
  "providers" => {
    model: Provider::Profile,
    date_column: nil, # no time axis — date_range rejected for this model
    columns: %w[code full_name status availability],
    filters: {
      "status" => {column: :status, kind: :enum},
      "provider" => {
        kind: :id, # name OR #-code, resolved to ids (hybrid search ∪ code lookup)
        columns: %i[id],
        resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
        conditions: ->(ids) { {id: ids} },
        not_found: "no provider found matching '%s'"
      },
      # Mirrors Provider::Profile#availability: busy == owns an in_session
      # calendar event right now. :virtual — computed from events, not a
      # column; Spec validates the value against :values, the Runner applies
      # the :scope lambda to rewrite the relation ("in session?" == busy).
      "availability" => {
        kind: :virtual,
        values: %w[available busy],
        hint: "busy = currently in session",
        scope: lambda { |rel, value|
          in_session = Calendar::Event.status_in_session
            .where(owner_type: "Provider::Profile").select(:owner_id)
          value == "busy" ? rel.where(id: in_session) : rel.where.not(id: in_session)
        }
      }
    },
    projection: lambda { |p|
      {code: p.code, full_name: p.full_name, status: p.status, availability: p.availability}
    }
  },
  "orders" => {
    model: Commerce::Order,
    date_column: :created_at,
    columns: %w[code receipt_number status total customer_name attendant_code created_at completed_at],
    # Polymorphic associations — preload (not includes/eager_load) so the
    # projection's o.customer / o.attendant don't N+1 per row.
    preload: %i[customer attendant],
    filters: {
      "status" => {column: :status, kind: :enum},
      "customer" => {
        kind: :id,
        columns: %i[customer_type customer_id], # polymorphic on orders too
        resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
        conditions: ->(ids) { {customer_type: "Customer::Record", customer_id: ids} },
        not_found: "no customer found matching '%s'"
      },
      "provider" => {
        kind: :id,
        columns: %i[attendant_type attendant_id], # attendant IS the provider
        resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
        conditions: ->(ids) { {attendant_type: "Provider::Profile", attendant_id: ids} },
        not_found: "no provider found matching '%s'"
      }
    },
    projection: lambda { |o|
      {
        code: o.hashid,
        receipt_number: o.receipt_number,
        status: o.status,
        total: o.total.format,
        customer_name: o.customer.try(:full_name),
        attendant_code: o.attendant.try(:code),
        created_at: o.created_at.iso8601,
        completed_at: o.completed_at&.iso8601
      }
    }
  }
}.freeze
```

- `columns:` is the static output contract: rendered into the tool description AND used
  as the CSV header. A registry drift-guard spec asserts it matches the projection's keys
  for every model.
- `preload:` (optional) lists association names the Runner preloads before projecting —
  sessions and orders both walk polymorphic associations per row in their projection
  (`customer`/`owner`, `customer`/`attendant`), so both declare it to avoid an N+1.
  Preload, not `includes`/`eager_load`, since the associations are polymorphic.
- Every column a filter touches must be index-backed (same discipline as the analytics
  registry, asserted in the registry spec — `:column` for plain kinds, the `columns:`
  array for `:id` kinds).
- Enum filter values are derived at description-build time from the AR model's
  `defined_enums[column]` — no hand-maintained value lists. (Verified: `Calendar::Event`,
  `Commerce::Order`, and `Provider::Profile` all declare Rails `enum :status`.)

#### Person filters: name or code, never ids — with a forced owner-type pin

Agents deal exclusively in names and #-codes; internal ids are never exposed to or
accepted from the LLM, so the registry has **no raw id filters**. Every model uses the
same two person filter names — `customer` and `provider` — each accepting a full/partial
name OR a #-code; the entry's `resolve_id` lambda resolves the reference through
`Resolvers` to an array of internal ids, then `conditions` expands them to type-pinned
conditions. All the person associations involved are polymorphic (`Calendar::Event`
`owner`/`customer`, `Commerce::Order` `customer`/`attendant`), so every expansion pins
the type column alongside the id — an id probe without the type pin could match an
Organization with the same integer id. On orders, `provider` maps to the `attendant`
association (the provider who serviced the order): `attendant_type:
"Provider::Profile"` + `attendant_id`.

- A name legitimately matching several people becomes an `IN` over all matches — fuzzy
  list semantics, not a point lookup. `hybrid_search` is bounded (BM25 requires a real
  match; the vector arm has a distance ceiling), so garbage never resolves to
  nearest-neighbor noise.
- An unresolvable reference becomes a corrective error observation in the same message
  style as the other tools ("no provider found matching 'X'").

#### Default scope (`scope:`)

Each registry entry may declare a `scope:` lambda that the Runner applies to every
query's base relation, unconditionally. Sessions declares one: it excludes non-session
`Calendar::Event` rows (provider blocking events, late markers — they have no customer)
while keeping both provider-owned and generic-line (Organization-owned) queue sessions,
so "who's waiting"-style broadcast queries stay complete. The other entries need none.

### 3. `ReAct::Tools::Query::Resolvers`

Person reference → id array, `module_function`s `customer_ids(ref)` and
`provider_ids(ref)`. Mirrors the resolution `find_customer`/`find_provider` already do:

- `customer_ids`: scope is `Customer::Record.identified.or(Customer::Record.anonymous.today)`;
  union of `scope.hybrid_search(ref, match: "name", limit: 8)` and
  `scope.find_by_hashid(ref, skip_invalid: true)`; compacted, ids deduped.
- `provider_ids`: union of `Provider::Profile.hybrid_search(ref, match: "name", limit: 8)`
  and `Provider::Profile.find_by(code: ref)`; compacted, ids deduped.
- Returns `[]` when nothing matches (the caller turns that into the `not_found` error).

### 4. `ReAct::Tools::Query::Spec` (validation)

Validates `{filters, date_range, limit}` against a registry entry. Records-only, so much
smaller than the analytics `Spec`:

- `RECORD_CAP = 150` (server-side limit cap).
- Filter ops by kind: `:enum` → `eq/in`; `:date` → `gt/lt/gte/lte/between`;
  `:id` → `eq` only (the value is one person reference; multiple matched people still
  expand to an `IN` internally); `:virtual` → `eq` only.
- `:virtual` filters back computed attributes with no column (e.g. providers
  `availability`): Spec validates the value against the entry's `values:` whitelist
  (bad value → structured error listing the allowed values) and hands the Runner the
  entry's relation-rewriting `scope:` lambda, called as `scope.(rel, value)`.
- `:id` filters are resolved here: strip a leading `#`, call the registry entry's
  `resolve_id` lambda (the one DB access Spec performs), and expand the returned id
  array through the entry's `conditions` lambda. Empty resolution → structured error
  from the entry's `not_found` template.
- `filters` is a JSON array of `{col, op, value}`; unknown column, invalid op, or
  op-not-allowed-for-kind → structured error `{code: :invalid_query, detail:}`. A single
  filter object (not array-wrapped) is accepted and treated as a one-element array; any
  other shape (not a Hash and not an Array of Hashes) → the friendly error "filters must
  be a JSON array of {col,op,value} objects" instead of a raw parse/`NoMethodError`.
- A blank `:id` filter value (e.g. `provider` = `""`) short-circuits straight to the
  entry's `not_found` error — never calls `resolve_id` (no `hybrid_search`/embedding
  lookup on an empty string).
- A `:date`-kind filter with op `between` is normalized the same way as an explicit
  `date_range` `{from,to}`: both values are parsed and widened to
  `beginning_of_day..end_of_day`, so the upper bound includes the whole last day instead
  of Postgres casting a bare date string to midnight and excluding it. Fewer than 2
  values or an unparsable date → "between needs [from, to]".
- `date_range` accepts the presets `today, yesterday, this_week, last_week, this_month,
  last_month, last_7_days, last_30_days` or `{"from","to"}` JSON, applied to the entry's
  `date_column`; rejected with an error for models without one (providers).
- Returns a query value object (entry + parsed filters + range + capped limit) or the
  error — never raises for bad LLM input; unexpected exceptions are logged
  (`Rails.logger.warn`) before being turned into the structured error.

### 5. `ReAct::Tools::Query::Runner` (execution)

- Builds `entry[:model].all`, applies the entry's `scope:` lambda when declared, preloads
  the entry's `preload:` associations when declared, applies date range on `date_column`,
  applies filters (op-based, or the pre-resolved
  `conditions` hash for `:id` filters), orders `date_column DESC` when the entry has one
  (deterministic newest-first; the cap keeps the most recent rows) and primary key DESC
  otherwise, fetches `limit + 1` to detect truncation, projects rows.
- Returns `{rows:, truncated:, recorded_at:}`. Read-only — never persists.

### 6. The tool: `ReAct::Tools::Query`

```ruby
# per-agent wiring
tool Tools::Query.new(models: %w[sessions])
```

- `initialize(models:)` — validated against `Registry::MODELS.keys` at construction; an
  unknown key raises at class load (fail fast), not at runtime.
- `name` = `"query"`.
- **Schema:** `model` (string; auto-defaulted when the whitelist has one entry), `filters`
  (JSON string), `date_range` (string), `limit` (integer). No mode/metric/group_by/order.
- **`call` flow:**
  1. Whitelist check: model outside `@models` → `Failure[:tool_error,
     "model \"X\" not available to this agent; available: sessions"]`.
  2. `Spec` validation → error becomes `Failure[:tool_error, detail]`.
  3. `Runner` → CSV render → `Success(csv_string)`.
  4. `rescue => e` → log warn + `Failure[:tool_error, ...]` (same resilience pattern as
     other ReAct tools).

  All call-time failures are corrective observations the agent can recover from within
  its step budget.

### 7. Auto-generated description

Built at construction from the scoped models' registry entries — the contract travels
with the tool, no per-agent role-prompt duplication:

- One block per allowed model: output `columns:`, then filter columns with allowed ops;
  `:enum` kinds enumerate live values from `defined_enums` (e.g. sessions status:
  `upcoming|cancelled|occured|in_session|tentative`) — this moves anti-hallucination
  status rules out of role prompts and into the tool contract.
- `:id` filter kinds labeled as person references (e.g. "a provider name or code") —
  consistent with the agents' names-and-codes world; no id language anywhere.
- `:virtual` kinds list their whitelisted values plus the entry's optional `hint:`
  (e.g. `availability (eq: available|busy; busy = currently in session)`).
- `date_range` presets listed only when the entry has a `date_column`.
- States that output is CSV, read-only, and rows are capped.

Example rendering for `models: %w[sessions]`:

```
Read-only record listing (CSV output, capped rows). Never invents data.
model: sessions
sessions — columns: code, customer_name, provider_code, status, starts_at, duration;
  filters: status (eq/in: upcoming|cancelled|occured|in_session|tentative),
  starts_at (date: gt/lt/gte/lte/between), list_date (date),
  provider (eq; provider name or code),
  customer (eq; customer name or code);
  date_range presets: today, yesterday, this_week, last_week, this_month, last_month,
  last_7_days, last_30_days, or {"from","to"} JSON.
```

### 8. CSV output format

Chosen over JSON to cut observation tokens: records-mode JSON repeats every projection key
on every row (~25–30 tokens/row of key overhead for sessions); CSV states the header once —
roughly 40–55% smaller on multi-row lists. mistral-small reads quoted CSV reliably at this
scale (≤150 rows, ~6–8 columns).

- Rendered with Ruby's `CSV` stdlib (`CSV.generate`) — correct quoting for values
  containing commas (e.g. `"Reyes, Alice"`).
- Header row from the entry's `columns:` — the same list advertised in the description,
  so results always match the contract.
- Metadata footer as a trailing `#` comment line: row count, truncation notice,
  `recorded_at`.

```
code,customer_name,provider_code,status,starts_at,duration
Q5X,"Reyes, Alice",P-ABC,in_session,2026-07-10T09:00:00+08:00,60
Q7K,Ben Cruz,P-XYZ,in_session,2026-07-10T09:30:00+08:00,45
# 2 rows, recorded_at 2026-07-10T10:02:11+08:00
```

- `truncated: true` appends `(more rows exist — narrow filters or raise limit)` to the
  footer.
- Empty result returns `no matching records. recorded_at <ts>` — no headerless CSV
  ambiguity for the model.

Aggregate output in `Analyze` is untouched — its grouped shape is already compact.

### 9. SessionAgent wiring

`app/domains/re_act/agents/session_agent.rb`:

- Add `tool Tools::Query.new(models: %w[sessions])`.
- Role prompt additions (surgical):
  - New rule: broadcast/"list all" questions over today's sessions → `query`, with one
    worked example:
    `query(filters:[{"col":"status","op":"eq","value":"in_session"}], date_range:"today")`.
  - Sharpen the existing `find_active_session` line: strictly one customer by code — for
    "everyone"/"all" use `query` instead.
- `policy max_steps: 6` unchanged. `AnalyticsAgent`, `Tools::Analyze`, and everything
  under `Assistant::Analytics` unchanged. No agent is wired to the customers/providers/
  orders scopes in this iteration.

## Error handling

| Case | Behavior |
| --- | --- |
| Unknown model key at construction | raise at class load |
| Model outside whitelist at call | `Failure[:tool_error, "...available: sessions"]` |
| Bad filters / date_range / column | `Spec` error detail passed through as tool_error |
| Unresolvable person reference in an `:id` filter | tool_error from the entry's `not_found` template, e.g. "no provider found matching 'P-404'" |
| date_range on a model without a date column | tool_error "date_range not supported for this model" |
| Engine exception | logged warn + generic tool_error |

## Testing (TDD)

Real records via factories (rspec-patterns; `acme-test-01` tenant):

`spec/domains/re_act/agents/tools/query/registry_spec.rb`:
- model_keys are exactly sessions/customers/providers/orders.
- for each registry model: `columns` matches `projection.call(factory_record).keys`
  (drift guard); every filter-backing column is index-backed; no filter key ends in
  `_id` (codes/names only); person filters uniformly named `customer`/`provider`
  (orders' `attendant` association is exposed as `provider`); constants frozen;
  sessions' `scope:` responds to call.

`spec/domains/re_act/agents/tools/query/spec_spec.rb`:
- filter parsing/validation: unknown column, bad op, op-not-allowed-for-kind, bad JSON.
- `:id` filters: a provider code and a customer code expand to the pinned polymorphic
  conditions (id array); leading `#` stripped; a name matching several people expands to
  all their ids; unresolvable reference → `not_found` error; non-`eq` op rejected.
- date_range: each preset resolves; `{from,to}` JSON; garbage → structured error;
  rejected for a model with `date_column: nil` (providers).
- limit capping at `RECORD_CAP`.

`spec/domains/re_act/agents/tools/query/runner_spec.rb`:
- sessions default `scope:` always applied: a provider blocking event (customer-less
  `Calendar::Event`) never appears in results.
- `status eq in_session` returns only in-session events; the `provider` filter returns
  only that provider's sessions; `date_range: "today"` scopes by `starts_at`;
  newest-first ordering; `limit + 1` truncation detection; read-only.
- a `date_column: nil` model (providers) lists deterministically without a date sort.

`spec/domains/re_act/agents/tools/query_spec.rb`:
- construction: unknown model key raises; valid keys accepted; multi-model scope makes
  `model` required in the schema.
- call-time whitelist: out-of-scope model → tool_error naming available models.
- description: contains scoped model's output columns, filter columns + real enum status
  values; does NOT mention unscoped models; person filters described as "name or code"
  (no id language anywhere).
- CSV: header from `columns:`, quoted values (name containing a comma), footer row count
  and `recorded_at`, truncation notice, empty-result message.
- Spec-error passthrough: bad filter column → Failure with detail.

`spec/domains/re_act/agents/session_agent_spec.rb` (exists): add coverage that the tool
roster includes `query` and its description is scoped to sessions only.

## Future adoption

Other agents opt in by wiring `Tools::Query.new(models: %w[...])` with their scope over
the seeded models (e.g. ClerkAgent → customers, a cashier-facing agent → orders) — no
tool-code changes. A new model needs only a registry entry.

## Trade-off noted

`Spec`/`Runner`/`Registry` intentionally duplicate a small amount of logic that also
exists in `Assistant::Analytics` (filter op grammar, date presets, record capping,
projection shapes) and `Resolvers` duplicates the `find_customer`/`find_provider`
resolution. This is the price of the ReAct domain owning its own query surface with zero
coupling to the Assistant domain — accepted deliberately; the records-only subset is
small and the two registries are free to evolve independently.
