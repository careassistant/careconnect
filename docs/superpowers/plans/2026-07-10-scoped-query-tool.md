# Scoped `Query` Tool Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A read-only, records-listing `query` tool for ReAct agents, scoped per agent to a whitelist of models via its own ReAct-domain registry (seeded with sessions, customers, providers, orders), returning CSV; wired into SessionAgent scoped to `sessions`.

**Architecture:** Five colocated units under `app/domains/re_act/agents/tools/`: `ReAct::Tools::Query` (the tool: LLM surface, auto-generated description, CSV rendering) with nested `Registry` (pure-data model whitelist), `Resolvers` (person name-or-code → id array, mirroring find_customer/find_provider), `Spec` (param validation + person resolution), and `Runner` (read-only AR execution). Zero use of `Assistant::Analytics` — the ReAct domain owns its own query surface. Spec: `docs/superpowers/specs/2026-07-10-scoped-query-tool-design.md`.

**Tech Stack:** Rails, Dry::Monads (Result), Ruby `csv` stdlib, `hybrid_search` (VectorEmbedding concern), RSpec + FactoryBot (real records, `acme-test-01` tenant auto-active in specs).

## Global Constraints

- **Never reference `Assistant::Analytics`** (Registry/Spec/Query) from any new file — the whole point is zero cross-domain coupling.
- **No auto-commit.** Project CLAUDE.md: the user reviews diffs and commits manually. Each task ends by staging files (`git add` is allowed) and reporting; do NOT run `git commit`.
- **Ruby commands need RVM:** prefix every rspec/rubocop run with `with-rvm` (e.g. `rtk proxy with-rvm bin/rspec …`).
- **Zeitwerk mapping:** `app/domains/re_act/agents/` is an autoload root with namespace `ReAct`, so `agents/tools/query.rb` → `ReAct::Tools::Query` and `agents/tools/query/registry.rb` → `ReAct::Tools::Query::Registry`. Files under `query/` must reopen `class Query` **without** restating the superclass.
- **Codes and names, never ids:** no filter accepts or exposes an internal id. Person filters (`kind: :id`) accept a name or #-code and are resolved server-side.
- **Freeze constants** (project rule). `# frozen_string_literal: true` on every file.
- **Run rubocop on changed files** at the end of each task and fix offenses: `rtk proxy with-rvm bin/rubocop <files>`.
- The tool is **records-only**: no mode/metric/group_by/order parameters anywhere.
- `RECORD_CAP = 150` server-side row cap.
- Tool contract (from `ReAct::Domain::Ports::Tool`): `Success(String|Hash)` → success observation; `Failure[:tool_error, msg]` → error observation. `context:` is a reserved param — never in schema.

---

### Task 1: Class shell + `ReAct::Tools::Query::Resolvers`

**Files:**
- Create: `app/domains/re_act/agents/tools/query.rb` (minimal class shell — nested files need the parent class; Task 5 fills it in)
- Create: `app/domains/re_act/agents/tools/query/resolvers.rb`
- Test: `spec/domains/re_act/agents/tools/query/resolvers_spec.rb`

**Interfaces:**
- Consumes: `Customer::Record` (scopes `.identified`, `.anonymous.today`, `find_by_hashid`), `Provider::Profile` (`find_by(code:)`), `hybrid_search(query, match: "name", limit:)` from the VectorEmbedding concern.
- Produces: `Resolvers.customer_ids(ref) → Array<id>` and `Resolvers.provider_ids(ref) → Array<id>` — deduped, `[]` when nothing matches. `ref` is a name or a raw code (caller strips any leading `#`).

- [ ] **Step 1: Write the failing test**

Create `spec/domains/re_act/agents/tools/query/resolvers_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query::Resolvers do
  describe ".customer_ids" do
    it "resolves a customer code to that customer's id" do
      customer = create(:customer_record)
      expect(described_class.customer_ids(customer.code)).to eq([customer.id])
    end

    it "resolves a name to ALL matching customers" do
      alice1 = create(:customer_record, name: "Alice Reyes")
      alice2 = create(:customer_record, name: "Alice Cruz")
      bob    = create(:customer_record, name: "Bob Santos")

      ids = described_class.customer_ids("Alice")

      expect(ids).to include(alice1.id, alice2.id)
      expect(ids).not_to include(bob.id)
    end

    it "returns an empty array for an unresolvable reference" do
      expect(described_class.customer_ids("C-404")).to eq([])
    end
  end

  describe ".provider_ids" do
    it "resolves a provider code to that provider's id" do
      provider = create(:provider_profile)
      expect(described_class.provider_ids(provider.code)).to eq([provider.id])
    end

    it "resolves a provider name" do
      provider = create(:provider_profile)
      expect(described_class.provider_ids(provider.full_name)).to include(provider.id)
    end

    it "returns an empty array for an unresolvable reference" do
      expect(described_class.provider_ids("P-404")).to eq([])
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/resolvers_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Tools::Query`

- [ ] **Step 3: Write the class shell and the resolvers**

Create `app/domains/re_act/agents/tools/query.rb` (shell only — Task 5 fills it in; Zeitwerk needs the parent class defined in the file matching the constant):

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    # Read-only, records-only listing tool scoped per agent to a whitelist of
    # Registry models. Filled in by Task 5 of
    # docs/superpowers/plans/2026-07-10-scoped-query-tool.md.
    class Query < Domain::Ports::Tool
    end
  end
end
```

Create `app/domains/re_act/agents/tools/query/resolvers.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      # Resolves a person reference (name or code) to internal ids for the
      # registry's :id filters. Mirrors Tools::FindCustomer /
      # Tools::FindProvider resolution: hybrid name search ∪ code lookup,
      # deduped. A name may legitimately match several people — the filter
      # becomes an IN over all of them (fuzzy list semantics, not a point
      # lookup). hybrid_search is bounded (BM25 needs a real match, the
      # vector arm has a distance ceiling), so garbage resolves to [].
      module Resolvers
        module_function

        NAME_MATCH_LIMIT = 8

        def customer_ids(ref)
          scope   = Customer::Record.identified.or(Customer::Record.anonymous.today)
          matches = scope.hybrid_search(ref, match: "name", limit: NAME_MATCH_LIMIT).to_a
          matches += Array(customer_by_code(scope, ref))
          matches.compact.map(&:id).uniq
        end

        def provider_ids(ref)
          matches = Provider::Profile.hybrid_search(ref, match: "name", limit: NAME_MATCH_LIMIT).to_a
          matches += Array(Provider::Profile.find_by(code: ref))
          matches.compact.map(&:id).uniq
        end

        def customer_by_code(scope, code)
          scope.find_by_hashid(code, skip_invalid: true)
        rescue ActiveRecord::RecordNotFound
          nil
        end
        private_class_method :customer_by_code
      end
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/resolvers_spec.rb`
Expected: PASS (6 examples)

- [ ] **Step 5: Rubocop + stage**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/query.rb app/domains/re_act/agents/tools/query/resolvers.rb spec/domains/re_act/agents/tools/query/resolvers_spec.rb
rtk git add app/domains/re_act/agents/tools/query.rb app/domains/re_act/agents/tools/query/resolvers.rb spec/domains/re_act/agents/tools/query/resolvers_spec.rb
```

Fix any offenses. Do NOT commit — report; the user commits.

---

### Task 2: `ReAct::Tools::Query::Registry`

**Files:**
- Create: `app/domains/re_act/agents/tools/query/registry.rb`
- Test: `spec/domains/re_act/agents/tools/query/registry_spec.rb`

**Interfaces:**
- Consumes: `Calendar::Event`, `Customer::Record`, `Provider::Profile`, `Commerce::Order`; `Resolvers` (Task 1) inside lazy lambdas.
- Produces: `Registry.fetch(key) → Hash | nil` with keys `:model, :date_column, :columns, :scope, :filters, :projection`; `Registry.model_keys → Array<String>`; `Registry::MODELS` frozen hash. Plain filter defs are `{column: Symbol, kind: :enum | :date}`; person filter defs are `{kind: :id, columns: Array<Symbol>, resolve_id: Proc, conditions: Proc, not_found: String}`. `scope:` is an optional lambda `(rel) → rel` the Runner applies when present (sessions declares one).

- [ ] **Step 1: Write the failing test**

Create `spec/domains/re_act/agents/tools/query/registry_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query::Registry do
  it "exposes the seeded model keys" do
    expect(described_class.model_keys).to contain_exactly("sessions", "customers", "providers", "orders")
  end

  it "returns nil for an unknown key" do
    expect(described_class.fetch("accounts")).to be_nil
  end

  it "fetches the sessions entry with the required shape" do
    entry = described_class.fetch("sessions")
    expect(entry[:model]).to eq(Calendar::Event)
    expect(entry[:date_column]).to eq(:starts_at)
    expect(entry[:columns]).to eq(%w[code customer_name provider_code status starts_at duration])
    expect(entry[:filters].keys).to contain_exactly("status", "starts_at", "list_date", "provider", "customer")
    expect(entry[:scope]).to respond_to(:call)
    expect(entry[:projection]).to respond_to(:call)
  end

  it "gives providers no date axis" do
    expect(described_class.fetch("providers")[:date_column]).to be_nil
  end

  it "names person filters uniformly — orders' attendant association is exposed as provider" do
    expect(described_class.fetch("orders")[:filters].keys).to contain_exactly("status", "customer", "provider")
  end

  it "exposes only name-or-code person filters — never raw ids" do
    described_class::MODELS.each_value do |entry|
      expect(entry[:filters].keys.grep(/_id\z/)).to be_empty
    end
  end

  it "freezes the model table" do
    expect(described_class::MODELS).to be_frozen
  end

  # Drift guard: columns is the CSV header AND the description contract — it
  # must match what the projection actually emits, for every registry model.
  it "keeps columns in sync with the projection keys" do
    factories = {
      "sessions" => [:calendar_event, :in_session_customer],
      "customers" => [:customer_record],
      "providers" => [:provider_profile],
      "orders" => [:commerce_order]
    }
    described_class::MODELS.each do |key, entry|
      record = create(*factories.fetch(key))
      expect(entry[:projection].call(record).keys.map(&:to_s)).to eq(entry[:columns]),
        "#{key}: projection keys drifted from columns:"
    end
  end

  # Guard: every column a filter touches must be backed by a DB index —
  # :column for plain kinds, the :columns array for :id kinds.
  it "only declares index-backed filter columns" do
    described_class::MODELS.each do |key, entry|
      table   = entry[:model].table_name
      indexed = ActiveRecord::Base.connection.indexes(table).flat_map(&:columns).map(&:to_s)
      indexed << entry[:model].primary_key.to_s
      entry[:filters].each_value do |f|
        Array(f[:columns] || f[:column]).each do |column|
          expect(indexed).to include(column.to_s),
            "#{key}: filter column #{column} is not indexed on #{table}"
        end
      end
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/registry_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Tools::Query::Registry`

- [ ] **Step 3: Write the registry**

Create `app/domains/re_act/agents/tools/query/registry.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      # Per-model whitelist for the query tool. Pure data — no execution, no
      # Assistant::Analytics reference. Every filter-backing column is
      # index-backed (asserted by registry_spec). :columns is the static
      # output contract: rendered into the tool description AND used as the
      # CSV header; a drift guard asserts it matches the projection's keys.
      # Agents deal exclusively in names and #-codes, so person filters are
      # :id kinds resolved through Resolvers — never raw ids. :scope is an
      # optional default scope the Runner applies when present.
      module Registry
        module_function

        MODELS = {
          "sessions" => {
            model: Calendar::Event,
            date_column: :starts_at,
            columns: %w[code customer_name provider_code status starts_at duration],
            # Only customer-bearing events with known owner types: keeps
            # provider-owned AND generic-line (Organization-owned) queue
            # sessions visible, excludes provider blocking/late-marker events.
            scope: lambda { |rel|
              rel.where(owner_type: ["Provider::Profile", "Organization"])
                .where.not(customer_id: nil)
            },
            filters: {
              "status" => {column: :status, kind: :enum},
              "starts_at" => {column: :starts_at, kind: :date},
              "list_date" => {column: :list_date, kind: :date},
              "provider" => {
                kind: :id,
                columns: %i[owner_type owner_id],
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
            filters: {
              "created_at" => {column: :created_at, kind: :date}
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
            date_column: nil,
            columns: %w[code full_name status availability],
            filters: {
              "status" => {column: :status, kind: :enum}
            },
            projection: lambda { |p|
              {code: p.code, full_name: p.full_name, status: p.status, availability: p.availability}
            }
          },
          "orders" => {
            model: Commerce::Order,
            date_column: :created_at,
            columns: %w[code receipt_number status total customer_name attendant_code created_at completed_at],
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

        def fetch(key) = MODELS[key.to_s]

        def model_keys = MODELS.keys
      end
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/registry_spec.rb`
Expected: PASS (9 examples). If the index guard fails for a column, do NOT add an index in this task — report which column and stop for review.

- [ ] **Step 5: Rubocop + stage**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/query/registry.rb spec/domains/re_act/agents/tools/query/registry_spec.rb
rtk git add app/domains/re_act/agents/tools/query/registry.rb spec/domains/re_act/agents/tools/query/registry_spec.rb
```

Fix any offenses. Do NOT commit — report; the user commits.

---

### Task 3: `ReAct::Tools::Query::Spec` (validation + person resolution)

**Files:**
- Create: `app/domains/re_act/agents/tools/query/spec.rb`
- Test: `spec/domains/re_act/agents/tools/query/spec_spec.rb`

**Interfaces:**
- Consumes: a Registry entry hash (Task 2); the entry's `resolve_id` lambdas (Task 1's Resolvers — the one DB access Spec performs).
- Produces: `Spec.call(entry:, filters: nil, date_range: nil, limit: nil) → Spec::Result`.
  `Result = Struct.new(:query, :error)` — `error` is `nil` or `{code: :invalid_query, detail: String}`.
  `query` is `Validated = Struct.new(:entry, :filters, :date_range, :limit, keyword_init: true)`
  where each parsed filter is EITHER `{def: Hash, op: String, value: Object}` (plain
  kinds) OR `{conditions: Hash}` (`:id` kinds, already resolved to concrete — where
  polymorphic, type-pinned — conditions over an id array), `date_range` is a `Range` or
  nil, `limit` is a capped Integer. Also `Spec::RECORD_CAP = 150`, `Spec::DATE_OPS`, and
  `Spec::PRESETS` (hash of preset name → lambda), used by Task 5's description builder.
  Never raises for bad LLM input.

- [ ] **Step 1: Write the failing test**

Create `spec/domains/re_act/agents/tools/query/spec_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query::Spec do
  let(:entry) { ReAct::Tools::Query::Registry.fetch("sessions") }

  def call(**kwargs)
    described_class.call(entry:, **kwargs)
  end

  it "returns a Validated query with defaults for blank params" do
    result = call
    expect(result.error).to be_nil
    expect(result.query.entry).to eq(entry)
    expect(result.query.filters).to eq([])
    expect(result.query.date_range).to be_nil
    expect(result.query.limit).to eq(described_class::RECORD_CAP)
  end

  describe "filters" do
    it "parses a valid enum filter and defaults op to eq" do
      result = call(filters: '[{"col":"status","value":"in_session"}]')
      expect(result.error).to be_nil
      expect(result.query.filters.first).to include(op: "eq", value: "in_session")
    end

    it "accepts in with an array value on an enum column" do
      result = call(filters: '[{"col":"status","op":"in","value":["upcoming","in_session"]}]')
      expect(result.error).to be_nil
      expect(result.query.filters.first).to include(op: "in", value: %w[upcoming in_session])
    end

    it "accepts date ops on a date column" do
      result = call(filters: '[{"col":"starts_at","op":"gte","value":"2026-07-01"}]')
      expect(result.error).to be_nil
    end

    it "rejects an unknown column" do
      result = call(filters: '[{"col":"state","op":"eq","value":"open"}]')
      expect(result.error[:detail]).to include('unknown filter column "state"')
    end

    it "rejects an invalid operator" do
      result = call(filters: '[{"col":"status","op":"like","value":"x"}]')
      expect(result.error[:detail]).to include('invalid operator "like"')
    end

    it "rejects an op not allowed for the column kind" do
      result = call(filters: '[{"col":"status","op":"gt","value":"x"}]')
      expect(result.error[:detail]).to include("operator gt not allowed on status")
    end

    it "rejects invalid JSON" do
      result = call(filters: "not json[")
      expect(result.error[:detail]).to include("filters not valid JSON")
    end
  end

  describe "person filters (:id kind)" do
    it "resolves a provider code to pinned polymorphic owner conditions" do
      provider = create(:provider_profile)
      result = call(filters: %([{"col":"provider","value":"#{provider.code}"}]))
      expect(result.error).to be_nil
      expect(result.query.filters.first).to eq(
        conditions: {owner_type: "Provider::Profile", owner_id: [provider.id]}
      )
    end

    it "strips a leading # from a code before resolving" do
      customer = create(:customer_record)
      result = call(filters: %([{"col":"customer","value":"##{customer.code}"}]))
      expect(result.error).to be_nil
      expect(result.query.filters.first).to eq(
        conditions: {customer_type: "Customer::Record", customer_id: [customer.id]}
      )
    end

    it "resolves a name matching several people to all their ids" do
      alice1 = create(:customer_record, name: "Alice Reyes")
      alice2 = create(:customer_record, name: "Alice Cruz")
      result = call(filters: '[{"col":"customer","value":"Alice"}]')
      expect(result.error).to be_nil
      expect(result.query.filters.first[:conditions][:customer_id]).to include(alice1.id, alice2.id)
    end

    it "returns the not_found error for an unresolvable reference" do
      result = call(filters: '[{"col":"provider","value":"P-404"}]')
      expect(result.error[:detail]).to eq("no provider found matching 'P-404'")
    end

    it "rejects any op other than eq on a person filter" do
      result = call(filters: '[{"col":"provider","op":"in","value":["P-A"]}]')
      expect(result.error[:detail]).to include("operator in not allowed on provider")
    end
  end

  describe "date_range" do
    it "resolves every preset to a Range" do
      described_class::PRESETS.each_key do |preset|
        result = call(date_range: preset)
        expect(result.error).to be_nil, "preset #{preset}: #{result.error&.fetch(:detail)}"
        expect(result.query.date_range).to be_a(Range)
      end
    end

    it "parses an explicit {from,to} JSON range" do
      result = call(date_range: '{"from":"2026-07-01","to":"2026-07-08"}')
      expect(result.error).to be_nil
      expect(result.query.date_range.first).to eq(Time.zone.parse("2026-07-01").beginning_of_day)
      expect(result.query.date_range.last).to eq(Time.zone.parse("2026-07-08").end_of_day)
    end

    it "rejects a garbage date_range" do
      result = call(date_range: "someday")
      expect(result.error[:detail]).to include("not a known preset")
    end

    it "rejects date_range for a model without a date column" do
      providers = ReAct::Tools::Query::Registry.fetch("providers")
      result = described_class.call(entry: providers, date_range: "today")
      expect(result.error[:detail]).to include("date_range not supported")
    end
  end

  describe "limit" do
    it "caps at RECORD_CAP" do
      expect(call(limit: 9_999).query.limit).to eq(described_class::RECORD_CAP)
    end

    it "keeps a small explicit limit" do
      expect(call(limit: 5).query.limit).to eq(5)
    end

    it "falls back to the cap for non-positive limits" do
      expect(call(limit: 0).query.limit).to eq(described_class::RECORD_CAP)
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/spec_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Tools::Query::Spec`

- [ ] **Step 3: Write the implementation**

Create `app/domains/re_act/agents/tools/query/spec.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      # Validates raw LLM params against a Registry entry and produces a
      # Validated query value object, or a structured
      # {code: :invalid_query, detail:} error. The only DB access is the
      # resolve_id lookup behind :id filters — agents deal in names and
      # #-codes, never ids, so person references are resolved here and
      # expanded to concrete (type-pinned where polymorphic) conditions.
      # Never raises for bad LLM input — errors become corrective tool
      # observations.
      module Spec
        module_function

        RECORD_CAP = 150

        VALUE_OPS = %w[eq in].freeze
        DATE_OPS  = %w[gt lt gte lte between].freeze
        VALID_OPS = (VALUE_OPS + DATE_OPS).freeze

        Result    = Struct.new(:query, :error)
        Validated = Struct.new(:entry, :filters, :date_range, :limit, keyword_init: true)

        PRESETS = {
          "today" => -> { Time.zone.now.all_day },
          "yesterday" => -> { 1.day.ago.all_day },
          "this_week" => -> { Time.zone.now.all_week },
          "last_week" => -> { 1.week.ago.all_week },
          "this_month" => -> { Time.zone.now.all_month },
          "last_month" => -> { 1.month.ago.all_month },
          "last_7_days" => -> { 7.days.ago.beginning_of_day..Time.zone.now.end_of_day },
          "last_30_days" => -> { 30.days.ago.beginning_of_day..Time.zone.now.end_of_day }
        }.freeze

        def call(entry:, filters: nil, date_range: nil, limit: nil)
          parsed_filters = parse_filters(entry, filters)
          return parsed_filters if parsed_filters.is_a?(Result)

          range = parse_date_range(entry, date_range)
          return range if range.is_a?(Result)

          Result.new(
            Validated.new(entry:, filters: parsed_filters, date_range: range, limit: resolve_limit(limit)),
            nil
          )
        rescue => e
          fail!(e.message)
        end

        def fail!(detail)
          Result.new(nil, {code: :invalid_query, detail: detail})
        end
        private_class_method :fail!

        def parse_filters(entry, filters)
          return [] if filters.blank?

          raw = filters.is_a?(String) ? JSON.parse(filters) : filters
          parse_filter_array(entry, Array(raw))
        rescue JSON::ParserError => e
          fail!("filters not valid JSON: #{e.message}")
        end
        private_class_method :parse_filters

        def parse_filter_array(entry, raw)
          raw.map do |f|
            key  = (f["col"] || f[:col]).to_s
            fdef = entry[:filters][key]
            return fail!("unknown filter column #{key.inspect}") if fdef.nil?

            op = (f["op"] || f[:op] || "eq").to_s
            return fail!("invalid operator #{op.inspect}") unless VALID_OPS.include?(op)
            return fail!("operator #{op} not allowed on #{key}") unless op_allowed?(fdef[:kind], op)

            parsed = parse_one_filter(fdef, op, f["value"] || f[:value])
            return parsed if parsed.is_a?(Result)

            parsed
          end
        end
        private_class_method :parse_filter_array

        # Person filters resolve here: name-or-#-code → ids → concrete
        # (type-pinned where polymorphic) conditions. Plain filters stay
        # op-based for the Runner.
        def parse_one_filter(fdef, op, value)
          return {def: fdef, op: op, value: value} unless fdef[:kind] == :id

          ids = fdef[:resolve_id].call(value.to_s.strip.delete_prefix("#"))
          return fail!(format(fdef[:not_found], value)) if ids.empty?

          {conditions: fdef[:conditions].call(ids)}
        end
        private_class_method :parse_one_filter

        def op_allowed?(kind, opr)
          case kind
          when :date then DATE_OPS.include?(opr)
          when :id then opr == "eq"
          else VALUE_OPS.include?(opr)
          end
        end
        private_class_method :op_allowed?

        def parse_date_range(entry, date_range)
          return nil if date_range.blank?
          return fail!("date_range not supported for this model") if entry[:date_column].nil?

          preset = PRESETS[date_range.to_s]
          return preset.call if preset

          parse_explicit_date_range(date_range)
        end
        private_class_method :parse_date_range

        def parse_explicit_date_range(date_range)
          parsed = date_range.is_a?(String) ? JSON.parse(date_range) : date_range
          from   = Time.zone.parse((parsed["from"] || parsed[:from]).to_s).beginning_of_day
          to     = Time.zone.parse((parsed["to"] || parsed[:to]).to_s).end_of_day
          from..to
        rescue JSON::ParserError, TypeError, ArgumentError, NoMethodError
          fail!("date_range #{date_range.inspect} is not a known preset or {from,to}")
        end
        private_class_method :parse_explicit_date_range

        def resolve_limit(limit)
          requested = limit.to_i
          return RECORD_CAP if requested <= 0

          [requested, RECORD_CAP].min
        end
        private_class_method :resolve_limit
      end
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/spec_spec.rb`
Expected: PASS (20 examples)

- [ ] **Step 5: Rubocop + stage**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/query/spec.rb spec/domains/re_act/agents/tools/query/spec_spec.rb
rtk git add app/domains/re_act/agents/tools/query/spec.rb spec/domains/re_act/agents/tools/query/spec_spec.rb
```

Fix any offenses. Do NOT commit — report; the user commits.

---

### Task 4: `ReAct::Tools::Query::Runner` (execution)

**Files:**
- Create: `app/domains/re_act/agents/tools/query/runner.rb`
- Test: `spec/domains/re_act/agents/tools/query/runner_spec.rb`

**Interfaces:**
- Consumes: `Spec::Validated` (Task 3) — filters are op-based hashes or pre-resolved `{conditions:}` hashes.
- Produces: `Runner.call(validated) → {rows: Array<Hash>, truncated: Boolean, recorded_at: String}` — the entry's `scope:` lambda is applied to the base relation when declared; rows projected through the registry projection; ordered `date_column DESC` when the entry has one, primary key DESC otherwise. Read-only; never persists.

- [ ] **Step 1: Write the failing test**

Create `spec/domains/re_act/agents/tools/query/runner_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query::Runner do
  let(:entry) { ReAct::Tools::Query::Registry.fetch("sessions") }

  def run(**kwargs)
    spec = ReAct::Tools::Query::Spec.call(entry:, **kwargs)
    raise spec.error[:detail] if spec.error

    described_class.call(spec.query)
  end

  it "returns empty rows when nothing matches" do
    result = run(filters: '[{"col":"status","op":"eq","value":"in_session"}]')
    expect(result[:rows]).to eq([])
    expect(result[:truncated]).to be(false)
    expect(result[:recorded_at]).to be_present
  end

  it "always applies the registry default scope — customer-less events never appear" do
    create(:calendar_event, title: "Blocked", to_owner: create(:provider_profile))

    result = run

    expect(result[:rows]).to eq([])
  end

  it "filters by enum status and projects through the registry projection" do
    create(:calendar_event, :queued_customer)
    in_session = create(:calendar_event, :in_session_customer)

    result = run(filters: '[{"col":"status","op":"eq","value":"in_session"}]')

    expect(result[:rows].size).to eq(1)
    row = result[:rows].first
    expect(row[:code]).to eq(in_session.hashid)
    expect(row[:status]).to eq("in_session")
    expect(row.keys.map(&:to_s)).to eq(entry[:columns])
  end

  it "filters by the provider person filter through resolved pinned conditions" do
    provider = create(:provider_profile)
    create(:calendar_event, :queued_customer) # generic line, other owner
    mine = create(:calendar_event, :queued_customer, to_owner: provider)

    result = run(filters: %([{"col":"provider","value":"#{provider.code}"}]))

    expect(result[:rows].map { |r| r[:code] }).to eq([mine.hashid])
  end

  it "scopes by a date_range preset on starts_at" do
    create(:calendar_event, :queued_customer, booked_date: 2.days.ago)
    today = create(:calendar_event, :queued_customer, booked_date: 1.hour.from_now)

    result = run(date_range: "today")

    expect(result[:rows].map { |r| r[:code] }).to eq([today.hashid])
  end

  it "orders newest-first and flags truncation when over the limit" do
    earlier = create(:calendar_event, :queued_customer, booked_date: 1.hour.from_now)
    later   = create(:calendar_event, :queued_customer, booked_date: 2.hours.from_now)

    result = run(limit: 1)

    expect(result[:rows].map { |r| r[:code] }).to eq([later.hashid])
    expect(result[:truncated]).to be(true)
    expect(earlier.reload).to be_persisted
  end

  it "lists a model without a date column deterministically" do
    create(:provider_profile)
    create(:provider_profile)
    providers = ReAct::Tools::Query::Registry.fetch("providers")
    spec = ReAct::Tools::Query::Spec.call(entry: providers)

    result = described_class.call(spec.query)

    expect(result[:rows].size).to eq(2)
    expect(result[:rows].first.keys.map(&:to_s)).to eq(providers[:columns])
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/runner_spec.rb`
Expected: FAIL — `NameError: uninitialized constant ReAct::Tools::Query::Runner`

- [ ] **Step 3: Write the implementation**

Create `app/domains/re_act/agents/tools/query/runner.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      # Executes a Spec::Validated query as a read-only AR relation and
      # projects the rows. Never persists. The registry entry's :scope is
      # applied first when declared (default scope — e.g. sessions excludes
      # customer-less blocking/marker events). Deterministic newest-first
      # order (date column when the entry has one, primary key otherwise)
      # so the record cap keeps the most recent rows, not an arbitrary
      # slice.
      module Runner
        module_function

        def call(validated)
          entry = validated.entry
          rel   = entry[:model].all
          rel   = entry[:scope].call(rel) if entry[:scope]
          rel   = rel.where(entry[:date_column] => validated.date_range) if validated.date_range
          validated.filters.each { |f| rel = apply_filter(rel, f) }
          rel   = rel.order((entry[:date_column] || entry[:model].primary_key) => :desc)
          rows  = rel.limit(validated.limit + 1).to_a

          {
            rows: rows.first(validated.limit).map { |r| entry[:projection].call(r) },
            truncated: rows.size > validated.limit,
            recorded_at: Time.current.iso8601
          }
        end

        def apply_filter(rel, filter)
          # Person filters arrive pre-resolved by Spec as concrete conditions.
          return rel.where(filter[:conditions]) if filter[:conditions]

          column = filter[:def][:column]
          arel   = rel.klass.arel_table[column]
          case filter[:op]
          when "eq" then rel.where(column => filter[:value])
          when "in" then rel.where(column => Array(filter[:value]))
          when "gt" then rel.where(arel.gt(filter[:value]))
          when "lt" then rel.where(arel.lt(filter[:value]))
          when "gte" then rel.where(arel.gteq(filter[:value]))
          when "lte" then rel.where(arel.lteq(filter[:value]))
          when "between" then rel.where(column => Range.new(*Array(filter[:value]).first(2)))
          end
        end
        private_class_method :apply_filter
      end
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query/runner_spec.rb`
Expected: PASS (7 examples)

- [ ] **Step 5: Rubocop + stage**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/query/runner.rb spec/domains/re_act/agents/tools/query/runner_spec.rb
rtk git add app/domains/re_act/agents/tools/query/runner.rb spec/domains/re_act/agents/tools/query/runner_spec.rb
```

Fix any offenses. Do NOT commit — report; the user commits.

---

### Task 5: `ReAct::Tools::Query` — the tool (description, whitelist, CSV)

**Files:**
- Modify: `app/domains/re_act/agents/tools/query.rb` (replace the Task 1 shell body)
- Test: `spec/domains/re_act/agents/tools/query_spec.rb`

**Interfaces:**
- Consumes: `Registry.fetch/model_keys` (Task 2), `Spec.call` + `Spec::PRESETS` + `Spec::DATE_OPS` (Task 3), `Runner.call` (Task 4), `ReAct::Domain::Ports::Tool` contract, `Dry::Monads[:result]`.
- Produces: `ReAct::Tools::Query.new(models: Array<String>)`; `#name == "query"`;
  `#call(context:, model: nil, filters: nil, date_range: nil, limit: nil)` →
  `Success(String csv)` or `Failure[:tool_error, String]`. Not confirmable (base default).

- [ ] **Step 1: Write the failing test**

Create `spec/domains/re_act/agents/tools/query_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query do
  include Dry::Monads[:result]

  let(:tool) { described_class.new(models: %w[sessions]) }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "construction" do
    it "raises on an unknown model key" do
      expect { described_class.new(models: %w[sessions nope]) }
        .to raise_error(ArgumentError, /nope/)
    end
  end

  describe "#description" do
    it "advertises the scoped model's columns, filters, live enum values, and presets" do
      expect(tool.description).to include("sessions")
      expect(tool.description).to include("code, customer_name, provider_code, status, starts_at, duration")
      expect(tool.description).to include("upcoming|cancelled|occured|in_session|tentative")
      expect(tool.description).to include("provider (eq; provider name or code)")
      expect(tool.description).to include("customer (eq; customer name or code)")
      expect(tool.description).to include("today, yesterday, this_week")
      expect(tool.description).not_to match(/\b(owner_id|customer_id|internal id)\b/)
    end

    it "does not mention unscoped registry models" do
      expect(tool.description).not_to include("orders")
      expect(tool.description).not_to include("providers —")
    end
  end

  describe "#schema" do
    it "exposes only model/filters/date_range/limit, model optional for a single-model scope" do
      expect(tool.schema.keys).to contain_exactly(:model, :filters, :date_range, :limit)
      expect(tool.schema[:model][:required]).to be_nil
    end

    it "requires model for a multi-model scope" do
      multi = described_class.new(models: %w[sessions customers])
      expect(multi.schema[:model][:required]).to be(true)
    end
  end

  describe "#call" do
    it "renders matching records as CSV with header, quoting, and metadata footer" do
      customer = create(:customer_record, name: "Reyes, Alice")
      event    = create(:calendar_event, :in_session_customer, customer: customer)

      result = tool.call(
        context: tool_context,
        filters: '[{"col":"status","op":"eq","value":"in_session"}]'
      )

      csv = result.value!
      lines = csv.lines
      expect(lines.first.strip).to eq("code,customer_name,provider_code,status,starts_at,duration")
      expect(csv).to include('"Reyes, Alice"')
      expect(csv).to include(event.hashid)
      expect(lines.last).to match(/\A# 1 row, recorded_at /)
    end

    it "returns the empty-result message instead of headerless CSV" do
      result = tool.call(context: tool_context, filters: '[{"col":"status","op":"eq","value":"in_session"}]')
      expect(result.value!).to match(/\Ano matching records\. recorded_at /)
    end

    it "appends the truncation notice when rows exceed the limit" do
      create(:calendar_event, :queued_customer, booked_date: 1.hour.from_now)
      create(:calendar_event, :queued_customer, booked_date: 2.hours.from_now)

      result = tool.call(context: tool_context, limit: 1)

      expect(result.value!).to include("(more rows exist — narrow filters or raise limit)")
    end

    it "rejects a model outside the whitelist with a corrective error" do
      result = tool.call(context: tool_context, model: "orders")
      expect(result).to eq(Failure[:tool_error, 'model "orders" not available to this agent; available: sessions'])
    end

    it "passes Spec validation errors through as tool errors" do
      result = tool.call(context: tool_context, filters: '[{"col":"state","op":"eq","value":"x"}]')
      expect(result.failure[0]).to eq(:tool_error)
      expect(result.failure[1]).to include('unknown filter column "state"')
    end

    it "wraps unexpected runtime failures" do
      allow(ReAct::Tools::Query::Runner).to receive(:call).and_raise(StandardError, "boom")
      result = tool.call(context: tool_context)
      expect(result).to eq(Failure[:tool_error, "query failed: boom"])
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query_spec.rb`
Expected: FAIL — `ArgumentError`/`NoMethodError` (shell class has no initialize/name/description)

- [ ] **Step 3: Write the implementation**

Replace the body of `app/domains/re_act/agents/tools/query.rb` with:

```ruby
# frozen_string_literal: true

require "csv"

module ReAct
  module Tools
    # Read-only, records-only listing tool scoped per agent to a whitelist of
    # Registry models. The description is auto-generated from the registry
    # (output columns, filter columns, live enum values) so the contract
    # travels with the tool; person filters take names or #-codes, never ids;
    # output is CSV (header = registry columns) with a metadata footer. Fully
    # self-contained in the ReAct domain — see
    # docs/superpowers/specs/2026-07-10-scoped-query-tool-design.md.
    class Query < Domain::Ports::Tool
      include Dry::Monads[:result]

      def initialize(models:)
        unknown = models - Registry.model_keys
        raise ArgumentError, "unknown query model(s): #{unknown.join(", ")}" if unknown.any?

        @models = models.map(&:to_s).freeze
        super()
      end

      def name = "query"

      def description
        @description ||= <<~DESC
          Read-only record listing (CSV output, capped rows). Never invents data.
          model: #{@models.join("|")}
          #{@models.map { |key| model_block(key) }.join("\n")}
        DESC
      end

      def schema
        model_param = {type: :string, description: "one of: #{@models.join(", ")}"}
        model_param[:required] = true if @models.size > 1
        {
          model: model_param,
          filters: {type: :string, description: "JSON array of {col,op,value}"},
          date_range: {type: :string, description: "preset name or {from,to} JSON"},
          limit: {type: :integer, description: "row cap (capped server-side)"}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument
      def call(context:, model: nil, filters: nil, date_range: nil, limit: nil)
        key = model.presence || @models.first
        unless @models.include?(key.to_s)
          return Failure[:tool_error,
            "model #{key.to_s.inspect} not available to this agent; available: #{@models.join(", ")}"]
        end

        entry  = Registry.fetch(key)
        result = Spec.call(entry:, filters:, date_range:, limit:)
        return Failure[:tool_error, result.error[:detail]] if result.error

        Success(render_csv(entry[:columns], Runner.call(result.query)))
      rescue => e
        Rails.logger.warn("[ReAct::Tools::Query] #{e.class}: #{e.message}")
        Failure[:tool_error, "query failed: #{e.message}"]
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def model_block(key)
        entry = Registry.fetch(key)
        block = ["#{key} — columns: #{entry[:columns].join(", ")};"]
        block << "  filters: #{entry[:filters].map { |col, fdef| filter_doc(entry, col, fdef) }.join(", ")}."
        if entry[:date_column]
          block << "  date_range presets: #{Spec::PRESETS.keys.join(", ")}, or {\"from\",\"to\"} JSON."
        end
        block.join("\n")
      end

      def filter_doc(entry, col, fdef)
        case fdef[:kind]
        when :enum
          values = entry[:model].defined_enums[fdef[:column].to_s]&.keys || []
          "#{col} (eq/in: #{values.join("|")})"
        when :date
          "#{col} (date: #{Spec::DATE_OPS.join("/")})"
        when :id
          "#{col} (eq; #{col.tr("_", " ")} name or code)"
        end
      end

      def render_csv(columns, result)
        return "no matching records. recorded_at #{result[:recorded_at]}" if result[:rows].empty?

        csv = CSV.generate do |out|
          out << columns
          result[:rows].each { |row| out << columns.map { |col| row[col.to_sym] } }
        end
        count  = result[:rows].size
        footer = "# #{count} #{count == 1 ? "row" : "rows"}"
        footer += " (more rows exist — narrow filters or raise limit)" if result[:truncated]
        "#{csv}#{footer}, recorded_at #{result[:recorded_at]}"
      end
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query_spec.rb`
Expected: PASS (19 examples). If the enum-values assertion fails on ordering, fix the TEST to match `Calendar::Event.defined_enums["status"].keys` order (declaration order: upcoming, cancelled, occured, in_session, tentative) — never hardcode values in the implementation.

- [ ] **Step 5: Run all query-tool specs together**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/query_spec.rb spec/domains/re_act/agents/tools/query/`
Expected: PASS, 0 failures

- [ ] **Step 6: Rubocop + stage**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/query.rb spec/domains/re_act/agents/tools/query_spec.rb
rtk git add app/domains/re_act/agents/tools/query.rb spec/domains/re_act/agents/tools/query_spec.rb
```

Fix any offenses. Do NOT commit — report; the user commits.

---

### Task 6: Wire `query` into SessionAgent

**Files:**
- Modify: `app/domains/re_act/agents/session_agent.rb`
- Modify: `spec/domains/re_act/agents/session_agent_spec.rb`
- Modify: `app/domains/re_act/ARCHITECTURE.md`

**Interfaces:**
- Consumes: `Tools::Query.new(models: %w[sessions])` (Task 5).
- Produces: SessionAgent config whose tool roster includes `"query"`; unchanged gating (query is not confirmable). No agent is wired to customers/providers/orders scopes in this plan.

- [ ] **Step 1: Update the agent spec (failing first)**

In `spec/domains/re_act/agents/session_agent_spec.rb`, add `"query"` to the roster assertion — the `contain_exactly` list becomes:

```ruby
    expect(config.tools.map(&:name)).to contain_exactly(
      "list_queue",
      "queue_customer",
      "cancel_queued_customer",
      "start_queued_session",
      "finish_session",
      "find_active_session",
      "find_service",
      "find_product",
      "add_item_to_order",
      "transfer_customer",
      "list_available_providers",
      "query"
    )
```

(The existing gating example needs no edit — it asserts only the four gated names are confirmable, and `query` is not.)

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/session_agent_spec.rb`
Expected: FAIL — roster missing `"query"`

- [ ] **Step 3: Wire the tool and update the role prompt**

In `app/domains/re_act/agents/session_agent.rb`:

a) Add the tool after the last `tool` line (`tool Tools::ListAvailableProviders.new`):

```ruby
    tool Tools::Query.new(models: %w[sessions])
```

b) In the `## Rules` section of the role, replace this existing bullet:

```
      - "Who's waiting" / queue-status questions → call list_queue directly (no arguments).
        Don't confuse this with find_active_session, which needs a customer_code and only
        answers for that one customer.
```

with:

```
      - "Who's waiting" / queue-status questions → call list_queue directly (no arguments).
        Don't confuse this with find_active_session, which needs a customer_code and only
        answers for that ONE customer — never use it for "everyone"/"all".
      - Broadcast/"list all" questions over today's sessions ("who's in session right now",
        "list everyone in-session") → call query, e.g.
        query(filters:'[{"col":"status","op":"eq","value":"in_session"}]', date_range:"today").
```

No other role changes. `policy max_steps: 6` stays.

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/session_agent_spec.rb`
Expected: PASS (3 examples)

- [ ] **Step 5: Run the full ReAct suite as regression**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/`
Expected: PASS, 0 failures

- [ ] **Step 6: Update domain docs**

Per project rule ("update the corresponding document of the domain you are making change"): add a short subsection to `app/domains/re_act/ARCHITECTURE.md` under its tools section describing the `query` tool (own registry seeded with sessions/customers/providers/orders, records-only, person filters take names or codes, CSV output, SessionAgent scoped to `sessions`).

- [ ] **Step 7: Rubocop + stage**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/session_agent.rb spec/domains/re_act/agents/session_agent_spec.rb
rtk git add app/domains/re_act/agents/session_agent.rb spec/domains/re_act/agents/session_agent_spec.rb app/domains/re_act/ARCHITECTURE.md
```

Fix any offenses. Do NOT commit — report; the user reviews all staged work and commits.

---

## Verification (whole feature)

1. `rtk proxy with-rvm bin/rspec spec/domains/re_act/ spec/domains/assistant/analytics/` — everything green, analytics suite untouched and still green.
2. `rtk grep -n "Assistant::Analytics" app/domains/re_act/agents/tools/query.rb app/domains/re_act/agents/tools/query/` — expected: **zero matches** (the no-coupling constraint holds).
3. `rtk grep -rn "_id" app/domains/re_act/agents/tools/query/registry.rb` — only `columns:` index-guard arrays and `conditions:` internals reference id columns; no filter KEY ends in `_id`.
4. Report to the user for diff review and manual commit(s).
