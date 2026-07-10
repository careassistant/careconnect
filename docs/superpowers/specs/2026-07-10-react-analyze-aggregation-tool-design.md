# ReAct `analyze` Aggregation Tool — Design

**Date:** 2026-07-10
**Status:** Approved
**Companion:** docs/superpowers/specs/2026-07-10-scoped-query-tool-design.md (the records twin)

## 1. Problem

`ReAct::Tools::Analyze` today is a thin delegator into `Assistant::Analytics` —
the exact cross-domain coupling the records query tool was built to eliminate.
It also exposes raw-id filters (`customer_id`, `owner_id`, `attendant_id`,
`cashier_id`, `recipient_id`), contradicting the ReAct rule that agents deal
exclusively in names and `#`-codes. And it aggregates over raw tables, so
provider blocking events and late markers inflate session counts.

## 2. Decision summary (user-approved)

- **Rebuild `Tools::Analyze` in place** (approach A): same class name, same
  tool name `"analyze"`, new self-contained engine under `agents/tools/analyze/`.
  The old delegating `analyze.rb` and its spec are replaced. `Assistant::Analytics`
  itself stays untouched for its other consumers.
- **Aggregation only.** No `mode: "records"` — record listings belong to the
  records twin `ReAct::Tools::Query`. AnalyticsAgent gets both tools.
- **Models: `orders`, `invoices`, `customers`, `sessions`** — mirroring
  Assistant::Analytics' metrics and dimensions for those 4 models, ReAct-ified
  (person filters, `attendant` group renamed `provider`).
- **Output: CSV** with a metadata footer, like the records twin.
- **Scopes:** sessions reuse the records twin's default scope (provider/org-owned,
  customer present); customers stay **unscoped** so historical anonymous walk-ins
  count in aggregates (`patronage` breakdown, "new customers by day").
- **Sharing:** reuses `Query::Resolvers` (person resolution must not drift between
  the twins) and aliases `Query::Spec::PRESETS` (date presets likewise). Everything
  else — registry, spec, runner — is its own. Zero `Assistant::Analytics` references.

## 3. File layout

```
app/domains/re_act/agents/tools/analyze.rb            # tool shell (replaces the delegator)
app/domains/re_act/agents/tools/analyze/registry.rb   # ReAct::Tools::Analyze::Registry
app/domains/re_act/agents/tools/analyze/spec.rb       # ReAct::Tools::Analyze::Spec
app/domains/re_act/agents/tools/analyze/runner.rb     # ReAct::Tools::Analyze::Runner
```

Zeitwerk: `agents/` is an autoload root with namespace `ReAct`; files under
`analyze/` reopen `class Analyze` WITHOUT restating the superclass (same
convention as `query/`).

## 4. Tool shell (`analyze.rb`)

Mirrors `ReAct::Tools::Query`:

- `initialize(models:)` — subset of `Registry.model_keys`; unknown key →
  `ArgumentError` at construction. `@models` frozen.
- `name = "analyze"`.
- `description` — memoized, auto-generated from the scoped registry entries:
  one block per model listing metrics (money metrics marked), group_by keys,
  filters (enum kinds enumerate live `defined_enums` values; person kinds say
  "name or code"), date_range presets. States: aggregation-only, read-only,
  CSV output, groups capped, "never invent numbers". No id language anywhere.
- `schema`:
  - `model` — `{type: :string, description: "one of: ..."}`, `required: true`
    only when `@models.size > 1`.
  - `metric` — `{type: :string, description: "aggregate alias; default count"}`.
  - `group_by` — `{type: :string, description: "dimension to group by"}`.
  - `filters` — `{type: :string, description: "JSON array of {col,op,value}"}`.
  - `date_range` — `{type: :string, description: "preset name or {from,to} JSON"}`.
  - `order` — `{type: :string, description: '"value desc" or "value asc"'}`.
  - `limit` — `{type: :integer, description: "group cap (capped server-side)"}`.
- `call(context:, model: nil, metric: nil, group_by: nil, filters: nil,
  date_range: nil, order: nil, limit: nil)`:
  1. Resolve model key (default `@models.first`), whitelist check →
     corrective `Failure[:tool_error, ...]` listing available models.
  2. `Spec.call(entry:, metric:, group_by:, filters:, date_range:, order:, limit:)`
     → error becomes `Failure[:tool_error, detail]`.
  3. `Runner.call(validated)` → `render_csv` → `Success(String)`.
  4. Blanket `rescue => e` → `Rails.logger.warn` + `Failure[:tool_error,
     "analyze failed: #{e.message}"]`.

### CSV rendering

- Grouped: header `"#{group_key},#{metric}"`, one row per group, footer
  `# metric <metric> grouped by <group_key> (<N> groups), recorded_at <iso8601>`.
  Truncation appends ` (more groups exist — narrow filters or raise limit)`.
- Ungrouped: header `"#{metric}"`, single value row, footer
  `# metric <metric>, recorded_at <iso8601>`.
- Empty grouped result: `no groups. recorded_at <iso8601>`.
- Money values are pre-formatted strings ("₱1,234.00") — CSV quoting handles
  the comma.

## 5. Registry (`analyze/registry.rb`)

Pure data, frozen `MODELS`, `fetch(key)` / `model_keys` — same contract as the
records twin. Aggregate values are `[function, column_or_sql]`; a String column
means the runner wraps it in `Arel.sql` (kills Assistant::Analytics'
`duration_special_case?` hack).

```ruby
module ReAct
  module Tools
    class Analyze
      module Registry
        module_function

        PATRONAGE_SQL = "CASE WHEN email IS NULL AND msisdn IS NULL THEN 'walkin' ELSE 'regular' END"
        AVG_DURATION_SQL = "EXTRACT(EPOCH FROM (ends_at - starts_at))"

        PROVIDER_RESOLVER = ->(ids) { Provider::Profile.where(id: ids.compact).index_by(&:id) }
        PROVIDER_LABEL    = ->(rec) { rec&.code || "—" }

        MODELS = {
          "orders" => {
            model: Commerce::Order,
            date_column: :created_at,
            aggregates: {
              "count" => [:count, nil],
              "revenue" => [:sum, :total_cents],
              "avg_total" => [:average, :total_cents]
            },
            money: %w[revenue avg_total],
            groups: {
              "status" => {type: :column, sql: "status"},
              "day" => {type: :time, unit: :day},
              "hour" => {type: :time, unit: :hour},
              # Type-pinned: attendant is polymorphic — grouping raw attendant_id
              # across types can mislabel. Pin excludes non-provider attendants.
              "provider" => {type: :belongs_to, fk: :attendant_id,
                             pin: {attendant_type: "Provider::Profile"},
                             resolve: PROVIDER_RESOLVER, label: PROVIDER_LABEL},
              "service" => {type: :line_item, item_type: "Catalog::Service"},
              "product" => {type: :line_item, item_type: "Catalog::Product"}
            },
            filters: {
              "status" => {column: :status, kind: :enum},
              "created_at" => {column: :created_at, kind: :date},
              "customer" => {
                kind: :id,
                columns: %i[customer_type customer_id],
                resolve_id: ->(ref) { Query::Resolvers.customer_ids(ref) },
                conditions: ->(ids) { {customer_type: "Customer::Record", customer_id: ids} },
                not_found: "no customer found matching '%s'"
              },
              "provider" => {
                kind: :id,
                columns: %i[attendant_type attendant_id],
                resolve_id: ->(ref) { Query::Resolvers.provider_ids(ref) },
                conditions: ->(ids) { {attendant_type: "Provider::Profile", attendant_id: ids} },
                not_found: "no provider found matching '%s'"
              }
            }
          },
          "invoices" => {
            model: Commerce::Invoice,
            date_column: :created_at,
            aggregates: {
              "count" => [:count, nil],
              "total" => [:sum, :total_cents]
            },
            money: %w[total],
            groups: {
              "status" => {type: :column, sql: "status"},
              "direction" => {type: :column, sql: "direction"},
              "day" => {type: :time, unit: :day}
            },
            filters: {
              "status" => {column: :status, kind: :enum},
              "direction" => {column: :direction, kind: :enum},
              "created_at" => {column: :created_at, kind: :date},
              # recipient is polymorphic (Customer / Provider) — the two person
              # filters pin recipient_type accordingly.
              "customer" => {
                kind: :id,
                columns: %i[recipient_type recipient_id],
                resolve_id: ->(ref) { Query::Resolvers.customer_ids(ref) },
                conditions: ->(ids) { {recipient_type: "Customer::Record", recipient_id: ids} },
                not_found: "no customer found matching '%s'"
              },
              "provider" => {
                kind: :id,
                columns: %i[recipient_type recipient_id],
                resolve_id: ->(ref) { Query::Resolvers.provider_ids(ref) },
                conditions: ->(ids) { {recipient_type: "Provider::Profile", recipient_id: ids} },
                not_found: "no provider found matching '%s'"
              }
            }
          },
          "sessions" => {
            model: Calendar::Event,
            date_column: :starts_at,
            # Same visibility rule as the records twin: only customer-bearing
            # events with known owner types — blocking/marker events never
            # inflate counts or avg_duration.
            scope: lambda { |rel|
              rel.where(owner_type: ["Provider::Profile", "Organization"])
                .where.not(customer_id: nil)
            },
            aggregates: {
              "count" => [:count, nil],
              "avg_duration" => [:average, AVG_DURATION_SQL]
            },
            money: [],
            groups: {
              "status" => {type: :column, sql: "status"},
              "day" => {type: :time, unit: :day},
              "hour" => {type: :time, unit: :hour},
              # Pin required: the scope admits Organization-owned (generic queue)
              # sessions whose owner_id would otherwise collide with provider ids.
              "provider" => {type: :belongs_to, fk: :owner_id,
                             pin: {owner_type: "Provider::Profile"},
                             resolve: PROVIDER_RESOLVER, label: PROVIDER_LABEL}
            },
            filters: {
              "status" => {column: :status, kind: :enum},
              "starts_at" => {column: :starts_at, kind: :date},
              "list_date" => {column: :list_date, kind: :date},
              "provider" => {
                kind: :id,
                columns: %i[owner_type owner_id],
                resolve_id: ->(ref) { Query::Resolvers.provider_ids(ref) },
                conditions: ->(ids) { {owner_type: "Provider::Profile", owner_id: ids} },
                not_found: "no provider found matching '%s'"
              },
              "customer" => {
                kind: :id,
                columns: %i[customer_type customer_id],
                resolve_id: ->(ref) { Query::Resolvers.customer_ids(ref) },
                conditions: ->(ids) { {customer_type: "Customer::Record", customer_id: ids} },
                not_found: "no customer found matching '%s'"
              }
            }
          },
          "customers" => {
            model: Customer::Record,
            date_column: :created_at,
            # Deliberately UNSCOPED (unlike the records twin): aggregate history
            # must count anonymous walk-ins from past days — the patronage group
            # and "new customers by day" would undercount otherwise.
            aggregates: {"count" => [:count, nil]},
            money: [],
            groups: {
              "day" => {type: :time, unit: :day},
              "patronage" => {type: :column, sql: PATRONAGE_SQL}
            },
            filters: {
              "created_at" => {column: :created_at, kind: :date}
            }
          }
        }.freeze

        def fetch(key) = MODELS[key.to_s]

        def model_keys = MODELS.keys
      end
    end
  end
end
```

Notes:
- No `projection:` keys — this tool never lists records.
- No raw-id filters, no `cashier_id` (dropped; YAGNI — no agent asks per-cashier
  aggregate questions today), no presence filters (the `patronage` group answers
  walkin-vs-regular).
- All filter-backing columns are index-backed (verified against db/schema.rb:
  orders status/created_at/customer/attendant; invoices
  status/direction/created_at/recipient; sessions status/starts_at/list_date/
  owner/customer; customers created_at).

## 6. Spec (`analyze/spec.rb`)

Validates `{metric, group_by, filters, date_range, order, limit}` against a
registry entry. Same discipline as the records twin: never raises for bad LLM
input; blanket rescue logs and returns a structured error. Structs:

```ruby
Result    = Struct.new(:query, :error)
Validated = Struct.new(:entry, :metric, :group_key, :group_def,
                       :filters, :date_range, :order, :limit, keyword_init: true)
```

- `GROUP_CAP = 100`.
- `PRESETS = Query::Spec::PRESETS` — aliased, single source; presets must
  behave identically across the twins.
- **metric**: blank → `"count"`; unknown alias → error listing
  `entry[:aggregates].keys`.
- **group_by**: blank → nil (ungrouped); unknown → error listing
  `entry[:groups].keys`.
- **filters**: identical parsing rules to `Query::Spec` — JSON array of
  `{col,op,value}`, single Hash wrapped, non-hash elements → friendly shape
  error; unknown column / invalid op / op-not-allowed-for-kind → structured
  errors. Kinds: `:enum` → `eq/in`; `:date` → `gt/lt/gte/lte/between` with
  `between` end_of_day normalization; `:id` → `eq` only, blank-ref guard,
  resolved here through the registry's `resolve_id` → `conditions`
  (`not_found` template on empty resolution).
- **date_range**: preset or `{from,to}` JSON (beginning_of_day..end_of_day);
  all 4 models have a date column so no nil-date-column rejection path is
  reachable, but keep the guard for future models.
- **order**: `"value desc"`/`"value_desc"` → `:value_desc`; `"value asc"`/
  `"value_asc"` → `:value_asc`; blank → nil; anything else → `:key`.
- **limit**: `<= 0` → `GROUP_CAP`; else `min(requested, GROUP_CAP)`.

Implementation note: the filter-parsing rules are intentionally the same as
`Query::Spec` but NOT extracted into a shared module — the twins' Specs differ
in shape (`Validated` fields, caps, metric/group handling) and a forced shared
core would couple their internals. Only `Resolvers` and `PRESETS` are shared,
because those two must never drift.

## 7. Runner (`analyze/runner.rb`)

Read-only execution of a `Spec::Validated`. Returns
`{metric:, group_key:, groups: Array<[String, value]>, truncated:, recorded_at:}`
for the shell to render. Never persists.

- `base_relation`: `entry[:model].all` → `entry[:scope]` if present →
  date_range where → filters (conditions branch for resolved person filters,
  op case for the rest — same 7 ops as the records twin).
- **Group strategies:**
  - ungrouped → `[["all", aggregate(rel)]]` (the shell renders the bare value).
  - `:column` → `rel.group(Arel.sql(gdef[:sql]))` + aggregate.
  - `:time` → tenant-local bucket expression (carried over verbatim from
    Assistant::Analytics — the correctness fix, not the coupling):
    `(col AT TIME ZONE 'UTC' AT TIME ZONE <quoted tenant tz>)`, `DATE(...)` for
    `:day`, `EXTRACT(HOUR FROM ...)` for `:hour`. Tenant tz =
    `Organization.current.timezone.presence || Time.zone.name`.
  - `:belongs_to` → apply `gdef[:pin]` conditions when present, group by
    `gdef[:fk]`, aggregate, then resolve labels via `gdef[:resolve]` /
    `gdef[:label]` (unknown/nil → "—").
  - `:line_item` → `Commerce::OrderItem.where(order_id: base_relation.select(:id))
    .where(catalog_item_type: gdef[:item_type])`, group `catalog_item_id`;
    `sum(:amount_cents)` when the metric is `"revenue"`, `count` otherwise;
    labels via `item_type.safe_constantize` name lookup ("—" for missing).
- **aggregate(rel)**: `func == :count` → `rel.count`; String column →
  `rel.public_send(func, Arel.sql(column))`; Symbol → `rel.public_send(func, column)`.
- **finalize**: order groups (`:value_desc` / `:value_asc` / `:key` / insertion),
  truncate to `limit + 1` probe semantics (`truncated: groups.size > limit`),
  format money metrics via `Money.new(value.to_i, currency)` where currency =
  `Organization.current.currency.presence || "PHP"`.

## 8. AnalyticsAgent rewiring

```ruby
tool Tools::Analyze.new(models: %w[orders invoices customers sessions])
tool Tools::Query.new(models: %w[sessions customers orders providers])
```

- The agent keeps `agent_name "analytics"` and `max_steps: 6`.
- Role prompt updates: `mode:"records"` examples become `query(...)` examples;
  raw-id filter examples (`customer_id`, `owner_id`) become name-or-code person
  filters; the model list in `description` drops cashiers/services/products as
  *models* (service/product rankings survive as orders `group_by`); the "never
  invent a filter column / status value" duties now live in the tools'
  auto-generated descriptions, so the role keeps only the report-bucket recipes
  and orchestration rules (per-entity trend = filter + group_by, anchor ranges
  to recorded_at, one analyze call per report bucket).
- Old `analyze.rb` delegator and `spec/domains/re_act/agents/tools/analyze_spec.rb`
  are replaced by the new implementation and its specs.
- `Assistant::Analytics` (module + specs) untouched.

## 9. What this tool is NOT

- Not a records lister — `mode` param is gone; the records twin owns listings.
- Not wired to SessionAgent or any other agent in this plan — AnalyticsAgent is
  the only consumer; the registry exists for future agents to adopt subsets.
- Not a chart-data producer (unchanged note from the agent's role prompt).
- No cashiers/providers/services/products aggregate models — add registry
  entries when an agent needs them.

## 10. Testing

Same suite shape as the records twin, under
`spec/domains/re_act/agents/tools/analyze{,/registry,/spec,/runner}_spec.rb`:

- **Tool**: ReAct tool-port shared example; whitelist (`ArgumentError` at
  construction, corrective error for out-of-scope model at call); description
  auto-generation (live enum values, money marking, only scoped models, no
  id language); CSV rendering (grouped header/footer, ungrouped single value,
  money quoting, empty-groups message, truncation note); Spec error passthrough;
  blanket-rescue path.
- **Registry**: seeded keys; shape assertions (aggregates/groups/filters);
  frozen; no `_id` filter keys; index-backed filter columns guard (same
  factory-free schema assertion as the records twin); money keys ⊆ aggregates
  keys guard.
- **Spec**: defaults (count, ungrouped, GROUP_CAP); unknown metric/group/column/
  op errors; person filter resolution (pinned conditions, `#`-strip, blank ref,
  not_found); between normalization; presets identity with the records twin
  (`described_class::PRESETS.equal?(ReAct::Tools::Query::Spec::PRESETS)`);
  order resolution; limit capping.
- **Runner**: ungrouped count; column group; time group bucketing in tenant tz
  (near-local-midnight event lands on the local day); belongs_to provider group
  pins owner_type (an Organization-owned queue session with a colliding owner_id
  does NOT appear under the provider); line_item revenue and count; money
  formatting; sessions scope excludes blocking events from counts; value_desc
  ordering; truncation.
- **AnalyticsAgent**: wiring spec — has both tools, analyze scoped to the 4
  models, query scoped to its 4.

## 11. Constraints (binding)

- Never reference `Assistant::Analytics` from any file in this plan.
- Person filters accept a name OR `#`-code, never raw ids; resolution via
  `ReAct::Tools::Query::Resolvers` only.
- All polymorphic FK conditions and belongs_to groups are type-pinned.
- Read-only: no writes, no persisted state.
- Frozen registry constants; symbols for hash keys per project convention.
- Tenant-safe: no cross-schema access; tenant tz/currency from
  `Organization.current`.
- Rubocop clean; TDD per project guidelines.
