# Query registry model classes — design

Date: 2026-07-11
Status: approved
Depends on: `docs/superpowers/specs/2026-07-10-scoped-query-tool-design.md` (the tool this refactors)
Followed by: `2026-07-11-root-query-resolution-design.md` (consumes the `columns:` API)

## Problem

`ReAct::Tools::Query::Registry::MODELS` is a single ~230-line frozen hash
holding five models' definitions. Two pressures:

1. **Per-agent column scoping.** The root-agent resolution work (companion
   spec) needs a customers view exposing only `code`/`full_name` — a
   *structural* capability boundary (the agent never sees `phone`/`email`),
   not a prompt-restraint one. The registry has no way to express a column
   subset per tool instantiation.
2. **Declared-twice drift.** Each entry declares `columns` (CSV header +
   description contract) and a separate `projection` lambda; a drift-guard
   spec keeps them in sync. Deriving both from one declaration makes the
   drift impossible instead of caught.

## Decision

Each registry model becomes a class under
`app/domains/re_act/agents/tools/query/models/`, namespaced
`ReAct::Tools::Query::Models::*`:

```
query/models/base.rb        # DSL + entry emission + column subsetting
query/models/customers.rb
query/models/providers.rb
query/models/sessions.rb
query/models/orders.rb
query/models/invoices.rb
```

### Base DSL (class level)

Scalar attributes use `Dry::Core::ClassAttributes` (`defines` — dry-core is
already in the bundle and the domain's established style: `ReAct::Container`,
`ActionContract`). They take VALUES, not blocks — `scope` a lambda,
`preload` an array — matching the lambda-as-value style of the hash this
replaces. `Base` sets nil defaults for `date_column`/`scope`/`preload`
(unset `defines` attributes read as Dry's truthy `Undefined`, which would
break `Runner`'s presence checks). The `column`/`filter` accumulators stay
hand-rolled (no dry equivalent for name→block maps).

```ruby
class Customers < Base
  key "customers"
  backing Customer::Record
  date_column :created_at
  scope ->(rel) { rel.identified.or(rel.anonymous.today) }
  # preload %i[assoc assoc]  — when the projection reads associations

  column(:code, &:code)
  column(:full_name, &:full_name)
  column(:phone, &:msisdn)
  column(:email, &:email)
  column(:patronage, &:patronage)
  column(:created_at) { |c| c.created_at.iso8601 }

  filter "created_at", column: :created_at, kind: :date
  filter "customer", kind: :id, columns: %i[id],
    resolve_id: ->(ref) { Resolvers.customer_ids(ref) },
    conditions: ->(ids) { {id: ids} },
    not_found: "no customer found matching '%s'"
end
```

Declaration order of `column` calls defines CSV column order. Multi-line
extractors (providers' `availability`/`next_free_at`) live as blocks or
private class methods on their model class — `provider_availability` and the
availability virtual filter move into `Models::Providers` unchanged.

### Instance side

- `initialize(columns: <all declared>)` — validates the subset against the
  declared column names; unknown name raises `ArgumentError` at construction
  (same fail-fast moment as `Query.new`'s unknown-model check today).
  Codes-only invariant is preserved by construction: no `id` column exists
  to select.
- `#entry` — emits the **same hash shape `Spec` and `Runner` consume
  today** (`:model`, `:date_column`, `:columns`, `:scope`, `:preload`,
  `:filters`, `:projection`), with `:columns` sliced to the instance subset
  and `:projection` composed from only the selected extractors.
  `Spec`/`Runner` do not change at all.
- `#key` — the registry string key, used by `Query#call`'s whitelist check
  and error messages.

### Registry and Query surface

- `Registry` shrinks to `MODELS = {"customers" => Models::Customers, ...}`;
  `fetch(key)` returns a **default instance's entry** and `model_keys` the
  keys — every current caller (Spec/Runner/specs/analyze resolvers comment)
  keeps working.
- `Query.new(models:)` accepts a mix of strings (→ default instances) and
  `Models::Base` instances. `#description` and `render_csv` read the
  instance's (possibly sliced) columns; the whitelist check and the
  `model` param resolution key off `#key`.

## Hard compatibility constraints

1. **Byte-identical descriptions for default instances.** The generated tool
   description is embedded in every body-matched leaf cassette; any drift
   silently invalidates recordings. A pinning spec captures the current
   rendered description block per model as a fixture string and asserts the
   default instance reproduces it exactly.
2. **Zero cassette re-records.** Verified by replaying the full
   `spec/domains/re_act/integration` suite untouched after the refactor.
3. **Entry hash shape unchanged** — `Spec`, `Runner`, and their specs keep
   their current reads (call sites may update how they obtain the entry,
   assertions unchanged).

## Testing

- `registry_spec` reshapes to read through default instances; the
  seeded-keys, filter-uniformity, no-raw-ids, index-backed-filter, and
  drift-guard examples keep their assertions. (Drift is now impossible by
  construction; the guard stays as belt-and-suspenders.)
- New: column subsetting (entry projects exactly the subset; CSV header
  matches; description omits unselected columns), unknown-column
  `ArgumentError`, description pinning (constraint 1).
- `query_spec`: accepts model instances alongside strings; scoped-instance
  description assertions.

## Out of scope

- Per-instance **filter** subsetting (`filters:` kwarg) — filters leak no
  output data; add only when a need appears.
- The analyze registry — same pattern, later, when a need appears.
- Any agent wiring or prompt change (companion spec).

## Rollout

One commit series, pure refactor: no agent files, no prompts, no cassettes.
ARCHITECTURE.md's query section gains a paragraph on per-instance column
scoping.
