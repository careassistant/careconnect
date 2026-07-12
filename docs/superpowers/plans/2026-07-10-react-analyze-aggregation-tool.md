# ReAct `analyze` Aggregation Tool Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rebuild `ReAct::Tools::Analyze` as a self-contained, aggregation-only analytics tool (own registry: orders, invoices, customers, sessions) and drop ReAct's last `Assistant::Analytics` dependency.

**Architecture:** Twin of `ReAct::Tools::Query` — thin composable shell (`analyze.rb`) plus nested `analyze/{registry,spec,runner}.rb`. Registry is pure data; Spec validates and resolves person filters; Runner executes read-only SQL (column/time/belongs_to/line_item group strategies, tenant-tz buckets, money formatting); shell renders CSV. `AnalyticsAgent` gets both twins.

**Tech Stack:** Rails / ActiveRecord (Postgres), Dry::Monads Result, RSpec + FactoryBot, ros-apartment multi-tenancy.

**Spec:** docs/superpowers/specs/2026-07-10-react-analyze-aggregation-tool-design.md

## Global Constraints

- NEVER reference `Assistant::Analytics` from any file created or modified in this plan. `Assistant::Analytics` itself (module + its specs) stays untouched.
- Person filters accept a name OR `#`-code, never raw ids; resolution goes through `ReAct::Tools::Query::Resolvers` only. No filter key may end in `_id`.
- All polymorphic FK conditions AND `belongs_to` group definitions are type-pinned (`customer_type`, `attendant_type`, `recipient_type`, `owner_type`).
- Read-only: no writes, no persisted state, no schema changes.
- Registry `MODELS` frozen; symbols for hash keys per project convention.
- Tenant tz = `Organization.current.timezone.presence || Time.zone.name`; currency = `Organization.current.currency.presence || "PHP"` (both are real string columns on organizations — no `respond_to?` guards).
- Zeitwerk: `app/domains/re_act/agents/` is an autoload root with namespace `ReAct`. Files under `agents/tools/analyze/` reopen `class Analyze` WITHOUT restating the superclass (the class is defined in `agents/tools/analyze.rb`, which already exists as the old delegator until Task 4 replaces its content in place).
- Run all Ruby commands through `with-rvm` and prefix shell commands with `rtk` (e.g. `rtk proxy with-rvm bin/rspec ...`).
- Commit after each task with a gitmoji message. NO Co-Authored-By or Claude-Session trailers.
- Rubocop must be clean on every changed file: `rtk proxy with-rvm bin/rubocop <files>`.
- Tests run in the `acme-test-01` tenant automatically (spec/support/database_cleaner.rb). Org defaults: timezone "Asia/Manila", currency "PHP".

---

### Task 1: `ReAct::Tools::Analyze::Registry`

**Files:**
- Create: `app/domains/re_act/agents/tools/analyze/registry.rb`
- Test: `spec/domains/re_act/agents/tools/analyze/registry_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::Query::Resolvers.customer_ids(ref)` / `.provider_ids(ref)` (existing; return `Array<id>`, `[]` on miss).
- Produces: `Registry.fetch(key) -> Hash | nil`, `Registry.model_keys -> Array<String>`. Entry keys: `:model`, `:date_column` (Symbol), optional `:scope` (`->(rel){...}`), `:aggregates` (`{"alias" => [func_symbol, column_symbol_or_sql_string_or_nil]}`), `:money` (`Array<String>`), `:groups` (`{"key" => gdef}`), `:filters` (`{"key" => fdef}`). Group gdef types: `{type: :column, sql: String}`, `{type: :time, unit: :day|:hour}`, `{type: :belongs_to, fk: Symbol, pin: Hash, resolve: lambda, label: lambda}`, `{type: :line_item, item_type: String}`. Filter fdefs identical in shape to the records twin's (`kind: :enum|:date|:id`).

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Analyze::Registry do
  it "exposes the seeded model keys" do
    expect(described_class.model_keys).to contain_exactly("orders", "invoices", "customers", "sessions")
  end

  it "returns nil for an unknown key" do
    expect(described_class.fetch("cashiers")).to be_nil
  end

  it "fetches the orders entry with the required shape" do
    entry = described_class.fetch("orders")
    expect(entry[:model]).to eq(Commerce::Order)
    expect(entry[:date_column]).to eq(:created_at)
    expect(entry[:aggregates].keys).to contain_exactly("count", "revenue", "avg_total")
    expect(entry[:groups].keys).to contain_exactly("status", "day", "hour", "provider", "service", "product")
    expect(entry[:filters].keys).to contain_exactly("status", "created_at", "customer", "provider")
  end

  it "scopes sessions like the records twin and pins the provider group" do
    entry = described_class.fetch("sessions")
    expect(entry[:scope]).to respond_to(:call)
    expect(entry[:groups]["provider"][:pin]).to eq(owner_type: "Provider::Profile")
    expect(entry[:groups]["provider"][:fk]).to eq(:owner_id)
  end

  it "pins the orders provider group on the polymorphic attendant" do
    gdef = described_class.fetch("orders")[:groups]["provider"]
    expect(gdef[:pin]).to eq(attendant_type: "Provider::Profile")
    expect(gdef[:fk]).to eq(:attendant_id)
  end

  it "leaves customers unscoped so historical walk-ins count in aggregates" do
    expect(described_class.fetch("customers")[:scope]).to be_nil
  end

  it "pins invoice person filters on the polymorphic recipient" do
    filters = described_class.fetch("invoices")[:filters]
    expect(filters["customer"][:conditions].call([1]))
      .to eq(recipient_type: "Customer::Record", recipient_id: [1])
    expect(filters["provider"][:conditions].call([2]))
      .to eq(recipient_type: "Provider::Profile", recipient_id: [2])
  end

  it "exposes only name-or-code person filters — never raw ids" do
    described_class::MODELS.each_value do |entry|
      expect(entry[:filters].keys.grep(/_id\z/)).to be_empty
    end
  end

  it "freezes the model table" do
    expect(described_class::MODELS).to be_frozen
  end

  it "declares money keys only for known aggregate aliases" do
    described_class::MODELS.each_value do |entry|
      next if entry[:money].empty?

      expect(entry[:aggregates].keys).to include(*entry[:money])
    end
  end

  it "gives every model with a :time group a date column" do
    described_class::MODELS.each do |key, entry|
      next unless entry[:groups].any? { |_, g| g[:type] == :time }

      expect(entry[:date_column]).not_to be_nil, "#{key}: :time group without date_column"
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

- [ ] **Step 2: Run it to make sure it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze/registry_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::Analyze::Registry` (or Zeitwerk NameError).

- [ ] **Step 3: Write the registry**

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Analyze
      # Per-model whitelist for the analyze tool. Pure data — no execution, no
      # Assistant::Analytics reference. Aggregate values are [function, column];
      # a String column is a SQL expression the Runner wraps in Arel.sql.
      # Person filters are :id kinds resolved through the records twin's
      # Resolvers — agents deal exclusively in names and #-codes, never ids.
      # belongs_to groups carry a :pin because every grouped FK here is
      # polymorphic — grouping the raw id across owner/attendant types would
      # mislabel rows. :scope is an optional default scope the Runner applies
      # first when present.
      module Registry
        module_function

        PATRONAGE_SQL    = "CASE WHEN email IS NULL AND msisdn IS NULL THEN 'walkin' ELSE 'regular' END"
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
              # Pin required: the scope admits Organization-owned (generic
              # queue) sessions whose owner_id would otherwise collide with
              # provider ids.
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
            # Deliberately UNSCOPED (unlike the records twin): aggregate
            # history must count anonymous walk-ins from past days — the
            # patronage group and "new customers by day" would undercount
            # otherwise.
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

- [ ] **Step 4: Run the spec — expect all green**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze/registry_spec.rb`
Expected: PASS (12 examples).

- [ ] **Step 5: Rubocop, then commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/analyze/registry.rb spec/domains/re_act/agents/tools/analyze/registry_spec.rb
rtk git add app/domains/re_act/agents/tools/analyze/registry.rb spec/domains/re_act/agents/tools/analyze/registry_spec.rb
rtk git commit -m "✨ ReAct analyze registry: 4 aggregation models, pinned groups"
```

---

### Task 2: `ReAct::Tools::Analyze::Spec`

**Files:**
- Create: `app/domains/re_act/agents/tools/analyze/spec.rb`
- Test: `spec/domains/re_act/agents/tools/analyze/spec_spec.rb`

**Interfaces:**
- Consumes: Registry entries (Task 1); `ReAct::Tools::Query::Spec::PRESETS` (existing frozen Hash of name → lambda returning a Range).
- Produces: `Spec.call(entry:, metric: nil, group_by: nil, filters: nil, date_range: nil, order: nil, limit: nil) -> Result`. `Result = Struct.new(:query, :error)`; `Validated = Struct.new(:entry, :metric, :group_key, :group_def, :filters, :date_range, :order, :limit, keyword_init: true)`. Parsed filter items are either `{conditions: Hash}` (resolved person filters) or `{def: fdef, op: String, value: value}`. `GROUP_CAP = 100`. `DATE_OPS` exposed for the shell's filter docs.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Analyze::Spec do
  let(:entry) { ReAct::Tools::Analyze::Registry.fetch("orders") }

  def call(**kwargs)
    described_class.call(entry:, **kwargs)
  end

  it "returns a Validated query with defaults for blank params" do
    result = call
    expect(result.error).to be_nil
    expect(result.query.entry).to eq(entry)
    expect(result.query.metric).to eq("count")
    expect(result.query.group_key).to be_nil
    expect(result.query.filters).to eq([])
    expect(result.query.date_range).to be_nil
    expect(result.query.order).to be_nil
    expect(result.query.limit).to eq(described_class::GROUP_CAP)
  end

  it "aliases PRESETS from the records twin so presets can never drift" do
    expect(described_class::PRESETS).to equal(ReAct::Tools::Query::Spec::PRESETS)
  end

  it "resolves a known metric" do
    expect(call(metric: "revenue").query.metric).to eq("revenue")
  end

  it "rejects an unknown metric listing the available aliases" do
    result = call(metric: "profit")
    expect(result.error[:detail]).to eq('unknown metric "profit"; available: count, revenue, avg_total')
  end

  it "resolves a known group_by with its definition" do
    result = call(group_by: "status")
    expect(result.query.group_key).to eq("status")
    expect(result.query.group_def).to eq(type: :column, sql: "status")
  end

  it "rejects an unknown group_by listing the available dimensions" do
    result = call(group_by: "cashier")
    expect(result.error[:detail])
      .to eq('unknown group_by "cashier"; available: status, day, hour, provider, service, product')
  end

  it "parses enum filters and defaults op to eq" do
    result = call(filters: '[{"col":"status","value":"completed"}]')
    expect(result.error).to be_nil
    expect(result.query.filters.first).to include(op: "eq", value: "completed")
  end

  it "resolves a customer person filter to pinned polymorphic conditions, stripping a leading #" do
    customer = create(:customer_record)
    result   = call(filters: %([{"col":"customer","value":"##{customer.code}"}]))
    expect(result.error).to be_nil
    expect(result.query.filters.first[:conditions])
      .to eq(customer_type: "Customer::Record", customer_id: [customer.id])
  end

  it "returns the not_found error for an unresolvable person reference" do
    result = call(filters: '[{"col":"customer","value":"zzzzzz"}]')
    expect(result.error[:detail]).to eq("no customer found matching 'zzzzzz'")
  end

  it "returns the not_found error for a blank person reference without querying" do
    expect(ReAct::Tools::Query::Resolvers).not_to receive(:customer_ids)
    result = call(filters: '[{"col":"customer","value":"#"}]')
    expect(result.error[:detail]).to eq("no customer found matching '#'")
  end

  it "rejects any op other than eq on a person filter" do
    result = call(filters: '[{"col":"customer","op":"in","value":["a"]}]')
    expect(result.error[:detail]).to eq("operator in not allowed on customer")
  end

  it "normalizes a between filter to beginning_of_day..end_of_day" do
    result = call(filters: '[{"col":"created_at","op":"between","value":["2026-07-01","2026-07-03"]}]')
    expect(result.error).to be_nil
    from, to = result.query.filters.first[:value]
    expect(from).to eq(Time.zone.parse("2026-07-01").beginning_of_day)
    expect(to).to eq(Time.zone.parse("2026-07-03").end_of_day)
  end

  it "rejects a malformed filters payload with the friendly shape error" do
    result = call(filters: '["status"]')
    expect(result.error[:detail]).to eq("filters must be a JSON array of {col,op,value} objects")
  end

  it "rejects an unknown filter column" do
    result = call(filters: '[{"col":"cashier_id","value":1}]')
    expect(result.error[:detail]).to eq('unknown filter column "cashier_id"')
  end

  it "resolves every preset to a Range" do
    described_class::PRESETS.each_key do |preset|
      result = call(date_range: preset)
      expect(result.error).to be_nil
      expect(result.query.date_range).to be_a(Range)
    end
  end

  it "rejects a garbage date_range" do
    result = call(date_range: "fortnight")
    expect(result.error[:detail]).to include("not a known preset")
  end

  it "resolves order aliases" do
    expect(call(order: "value desc").query.order).to eq(:value_desc)
    expect(call(order: "value_asc").query.order).to eq(:value_asc)
    expect(call(order: "weird").query.order).to eq(:key)
    expect(call.query.order).to be_nil
  end

  it "caps limit at GROUP_CAP" do
    expect(call(limit: 1000).query.limit).to eq(described_class::GROUP_CAP)
    expect(call(limit: 5).query.limit).to eq(5)
  end
end
```

- [ ] **Step 2: Run it to make sure it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze/spec_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::Analyze::Spec`.

- [ ] **Step 3: Write the Spec module**

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Analyze
      # Validates raw LLM params against a Registry entry and produces a
      # Validated query value object, or a structured {code: :invalid_query,
      # detail:} error. Person filters resolve here (name-or-#-code → pinned
      # polymorphic conditions) — the only DB access. Never raises for bad
      # LLM input — errors become corrective tool observations.
      module Spec
        module_function

        GROUP_CAP = 100

        VALUE_OPS = %w[eq in].freeze
        DATE_OPS  = %w[gt lt gte lte between].freeze
        VALID_OPS = (VALUE_OPS + DATE_OPS).freeze

        # Aliased from the records twin — date presets must never drift
        # between the two tools.
        PRESETS = Query::Spec::PRESETS

        Result    = Struct.new(:query, :error)
        Validated = Struct.new(:entry, :metric, :group_key, :group_def,
          :filters, :date_range, :order, :limit, keyword_init: true)

        # rubocop:disable Metrics/ParameterLists
        def call(entry:, metric: nil, group_by: nil, filters: nil, date_range: nil, order: nil, limit: nil)
          resolved_metric = resolve_metric(entry, metric)
          return resolved_metric if resolved_metric.is_a?(Result)

          group = resolve_group(entry, group_by)
          return group if group.is_a?(Result)

          parsed_filters = parse_filters(entry, filters)
          return parsed_filters if parsed_filters.is_a?(Result)

          range = parse_date_range(entry, date_range)
          return range if range.is_a?(Result)

          success(entry, resolved_metric, group, parsed_filters, range, order, limit)
        rescue => e
          Rails.logger.warn("[ReAct::Tools::Analyze::Spec] #{e.class}: #{e.message}")
          fail!(e.message)
        end
        # rubocop:enable Metrics/ParameterLists

        def fail!(detail)
          Result.new(nil, {code: :invalid_query, detail: detail})
        end
        private_class_method :fail!

        # rubocop:disable Metrics/ParameterLists
        def success(entry, metric, group, parsed_filters, range, order, limit)
          Result.new(
            Validated.new(
              entry:, metric:, group_key: group&.first, group_def: group&.last,
              filters: parsed_filters, date_range: range,
              order: resolve_order(order), limit: resolve_limit(limit)
            ),
            nil
          )
        end
        # rubocop:enable Metrics/ParameterLists
        private_class_method :success

        def resolve_metric(entry, metric)
          return "count" if metric.blank?

          alias_name = metric.to_s.split(":").first
          unless entry[:aggregates].key?(alias_name)
            return fail!("unknown metric #{metric.inspect}; available: #{entry[:aggregates].keys.join(", ")}")
          end

          alias_name
        end
        private_class_method :resolve_metric

        def resolve_group(entry, group_by)
          return nil if group_by.blank?

          gdef = entry[:groups][group_by.to_s]
          if gdef.nil?
            return fail!("unknown group_by #{group_by.inspect}; available: #{entry[:groups].keys.join(", ")}")
          end

          [group_by.to_s, gdef]
        end
        private_class_method :resolve_group

        def parse_filters(entry, filters)
          return [] if filters.blank?

          raw = filters.is_a?(String) ? JSON.parse(filters) : filters
          raw = [raw] if raw.is_a?(Hash)
          return fail!("filters must be a JSON array of {col,op,value} objects") unless valid_filter_shape?(raw)

          parse_filter_array(entry, raw)
        rescue JSON::ParserError => e
          fail!("filters not valid JSON: #{e.message}")
        end
        private_class_method :parse_filters

        def valid_filter_shape?(raw)
          raw.is_a?(Array) && raw.all?(Hash)
        end
        private_class_method :valid_filter_shape?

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
        # type-pinned conditions. Date `between` filters get end_of_day
        # normalization. Plain filters stay op-based for the Runner.
        def parse_one_filter(fdef, opr, value)
          return parse_between_filter(fdef, opr, value) if fdef[:kind] == :date && opr == "between"
          return {def: fdef, op: opr, value: value} unless fdef[:kind] == :id

          ref = value.to_s.strip.delete_prefix("#")
          return fail!(format(fdef[:not_found], value)) if ref.blank?

          ids = fdef[:resolve_id].call(ref)
          return fail!(format(fdef[:not_found], value)) if ids.empty?

          {conditions: fdef[:conditions].call(ids)}
        end
        private_class_method :parse_one_filter

        # Mirrors parse_explicit_date_range's end_of_day semantics so a
        # between filter's upper bound includes the whole last day.
        def parse_between_filter(fdef, opr, value)
          from_raw, to_raw = Array(value).first(2)
          return fail!("between needs [from, to]") if to_raw.nil?

          from = Time.zone.parse(from_raw.to_s)&.beginning_of_day
          to   = Time.zone.parse(to_raw.to_s)&.end_of_day
          return fail!("between needs [from, to]") if from.nil? || to.nil?

          {def: fdef, op: opr, value: [from, to]}
        rescue ArgumentError
          fail!("between needs [from, to]")
        end
        private_class_method :parse_between_filter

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

        def resolve_order(order)
          case order.to_s
          when "value desc", "value_desc" then :value_desc
          when "value asc", "value_asc" then :value_asc
          when "" then nil
          else :key
          end
        end
        private_class_method :resolve_order

        def resolve_limit(limit)
          requested = limit.to_i
          return GROUP_CAP if requested <= 0

          [requested, GROUP_CAP].min
        end
        private_class_method :resolve_limit
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec — expect all green**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze/spec_spec.rb`
Expected: PASS (18 examples).

- [ ] **Step 5: Rubocop, then commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/analyze/spec.rb spec/domains/re_act/agents/tools/analyze/spec_spec.rb
rtk git add app/domains/re_act/agents/tools/analyze/spec.rb spec/domains/re_act/agents/tools/analyze/spec_spec.rb
rtk git commit -m "✨ ReAct analyze Spec: validation + person-filter resolution"
```

---

### Task 3: `ReAct::Tools::Analyze::Runner`

**Files:**
- Create: `app/domains/re_act/agents/tools/analyze/runner.rb`
- Test: `spec/domains/re_act/agents/tools/analyze/runner_spec.rb`

**Interfaces:**
- Consumes: `Spec::Validated` (Task 2 struct — fields entry/metric/group_key/group_def/filters/date_range/order/limit).
- Produces: `Runner.call(validated) -> {metric: String, group_key: String|nil, groups: Array<[String, value]>, truncated: Boolean, recorded_at: String}`. Money metrics arrive pre-formatted (e.g. `"₱1,500.00"`); ungrouped results are `[["all", value]]`.

**Test-data notes (from earlier plans in this repo):**
- `:calendar_event` traits: `:queued_customer` (upcoming, today, owner defaults to the generic Organization line; pass `to_owner: provider` for a provider-owned one; forbids future `starts_at`), `:in_session_customer` (in_session with `ends_at`), `:tentative_booking` (allows future dates). `booked_date:` drives `starts_at`.
- Near-midnight events trip slot-availability validation — create at a daytime hour, then `update_columns(starts_at: ...)` to move them.
- `:commerce_order` factory: `status :draft`, customer attached; set money with `update_columns(total_cents: ...)` (totals may be recomputed by callbacks on save).
- `:commerce_order_item` factory: `order:`, `catalog_item:`, computes `amount_cents` from `unit_price` (Money.new(1000) → 1000 cents) × `unit_qty` (1).
- Catalog service factory: check `spec/factories/catalog/` for the exact name (`:catalog_service` expected); adapt if it differs.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Analyze::Runner do
  def run(model, **kwargs)
    entry = ReAct::Tools::Analyze::Registry.fetch(model)
    spec  = ReAct::Tools::Analyze::Spec.call(entry:, **kwargs)
    raise spec.error[:detail] if spec.error

    described_class.call(spec.query)
  end

  it "returns an ungrouped count with recorded_at" do
    create_list(:customer_record, 2)

    result = run("customers")

    expect(result[:metric]).to eq("count")
    expect(result[:group_key]).to be_nil
    expect(result[:groups]).to eq([["all", 2]])
    expect(result[:truncated]).to be(false)
    expect(result[:recorded_at]).to be_present
  end

  it "groups by an enum column" do
    create(:commerce_order, status: :completed)
    create_list(:commerce_order, 2, status: :draft)

    result = run("orders", group_by: "status")

    expect(result[:groups]).to contain_exactly(["completed", 1], ["draft", 2])
  end

  it "buckets day groups in the tenant timezone, not UTC" do
    # 00:30 local (Asia/Manila, +08) is 16:30 the PREVIOUS day in UTC — a raw
    # DATE(starts_at) would land the session on the wrong local day. Created
    # at a future noon (tentative bookings must be future) then moved via
    # update_columns to dodge slot-availability validation on the odd hour.
    day   = Date.current + 7.days
    event = create(:calendar_event, :tentative_booking, booked_date: day.noon)
    event.update_columns(starts_at: Time.zone.parse("#{day} 00:30"))

    result = run("sessions", group_by: "day")

    expect(result[:groups].map(&:first)).to include(day.to_s)
    expect(result[:groups].map(&:first)).not_to include((day - 1.day).to_s)
  end

  it "pins the provider group — organization-owned queue sessions never mislabel" do
    provider = create(:provider_profile)
    create(:calendar_event, :queued_customer, to_owner: provider)
    create(:calendar_event, :queued_customer) # generic line, Organization-owned

    result = run("sessions", group_by: "provider")

    expect(result[:groups]).to eq([[provider.code, 1]])
  end

  it "excludes blocking events from session counts via the default scope" do
    create(:calendar_event, title: "Blocked", to_owner: create(:provider_profile))

    result = run("sessions")

    expect(result[:groups]).to eq([["all", 0]])
  end

  it "computes avg_duration from the SQL expression" do
    create(:calendar_event, :in_session_customer)

    result = run("sessions", metric: "avg_duration")

    expect(result[:groups].first.first).to eq("all")
    expect(result[:groups].first.last.to_f).to be > 0
  end

  it "formats money metrics with the tenant currency" do
    create(:commerce_order).update_columns(total_cents: 150_000)

    result = run("orders", metric: "revenue")

    expect(result[:groups]).to eq([["all", Money.new(150_000, "PHP").format]])
  end

  it "groups line items by catalog service, summing amount_cents for revenue" do
    order   = create(:commerce_order)
    service = create(:catalog_service)
    create(:commerce_order_item, order:, catalog_item: service)

    result = run("orders", metric: "revenue", group_by: "service")

    expect(result[:groups]).to eq([[service.name, Money.new(1000, "PHP").format]])
  end

  it "applies a resolved person filter" do
    provider = create(:provider_profile)
    create(:calendar_event, :queued_customer, to_owner: provider)
    create(:calendar_event, :queued_customer, to_owner: create(:provider_profile))

    result = run("sessions", filters: %([{"col":"provider","value":"#{provider.code}"}]))

    expect(result[:groups]).to eq([["all", 1]])
  end

  it "scopes by a date_range preset" do
    create(:calendar_event, :queued_customer, booked_date: 1.hour.from_now)
    stale = create(:calendar_event, :tentative_booking, booked_date: 2.days.from_now)

    result = run("sessions", date_range: "today")

    expect(result[:groups]).to eq([["all", 1]])
    expect(stale.reload).to be_persisted
  end

  it "orders groups by value desc (sorted on raw values before formatting)" do
    create_list(:commerce_order, 2, status: :draft)
    create(:commerce_order, status: :completed)

    result = run("orders", group_by: "status", order: "value desc")

    expect(result[:groups]).to eq([["draft", 2], ["completed", 1]])
  end

  it "truncates to the limit and flags truncation" do
    create(:commerce_order, status: :draft)
    create(:commerce_order, status: :completed)

    result = run("orders", group_by: "status", limit: 1)

    expect(result[:groups].size).to eq(1)
    expect(result[:truncated]).to be(true)
  end
end
```

- [ ] **Step 2: Run it to make sure it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze/runner_spec.rb`
Expected: FAIL — `uninitialized constant ReAct::Tools::Analyze::Runner`.

- [ ] **Step 3: Write the Runner**

```ruby
# frozen_string_literal: true

module ReAct
  module Tools
    class Analyze
      # Executes a Spec::Validated aggregation as read-only SQL and returns
      # {metric:, group_key:, groups:, truncated:, recorded_at:} for the shell
      # to render. Group/aggregate computation happens in SQL; only label
      # resolution and money formatting happen in Ruby. Never persists. The
      # registry entry's :scope is applied first when declared.
      module Runner
        module_function

        def call(validated)
          groups = case validated.group_def&.fetch(:type, nil)
                   when nil then [["all", aggregate(base_relation(validated), validated)]]
                   when :column then column_group(validated)
                   when :time then time_group(validated)
                   when :belongs_to then belongs_to_group(validated)
                   when :line_item then line_item_group(validated)
                   end

          finalize(groups, validated)
        end

        # --- group strategies (return Array<[key, raw_value]>) ---

        def column_group(validated)
          rel = base_relation(validated).group(Arel.sql(validated.group_def[:sql]))
          aggregate(rel, validated).to_a
        end
        private_class_method :column_group

        # Day/hour buckets must use the tenant's local time, not the stored
        # UTC value — truncating the raw column lands an event just after
        # local midnight on the previous UTC day. Re-interpret as UTC, then
        # convert to the tenant zone.
        def time_group(validated)
          is_hour = validated.group_def[:unit] == :hour
          local   = local_time_expr(validated.entry[:date_column])
          expr    = is_hour ? "EXTRACT(HOUR FROM #{local})" : "DATE(#{local})"
          aggregate(base_relation(validated).group(Arel.sql(expr)), validated).map do |k, v|
            [is_hour ? k.to_i.to_s : k.to_s, v]
          end
        end
        private_class_method :time_group

        def local_time_expr(column)
          tz = ActiveRecord::Base.connection.quote(tenant_time_zone)
          "(#{column} AT TIME ZONE 'UTC' AT TIME ZONE #{tz})"
        end
        private_class_method :local_time_expr

        def tenant_time_zone
          Organization.current.timezone.presence || Time.zone.name
        end
        private_class_method :tenant_time_zone

        def belongs_to_group(validated)
          gdef    = validated.group_def
          rel     = base_relation(validated)
          rel     = rel.where(gdef[:pin]) if gdef[:pin]
          totals  = aggregate(rel.group(gdef[:fk]), validated)
          records = gdef[:resolve].call(totals.keys)
          totals.map { |id, value| [gdef[:label].call(records[id]), value] }
        end
        private_class_method :belongs_to_group

        # Revenue/count of the selected orders' line items of a catalog type,
        # scoped to the orders the spec selects (scope + date_range + filters).
        def line_item_group(validated)
          gdef  = validated.group_def
          items = Commerce::OrderItem
            .where(order_id: base_relation(validated).select(:id))
            .where(catalog_item_type: gdef[:item_type])
            .group(:catalog_item_id)

          totals = validated.metric == "revenue" ? items.sum(:amount_cents) : items.count
          klass  = gdef[:item_type].safe_constantize
          return [] if klass.nil?

          labels = klass.where(id: totals.keys).index_by(&:id)
          totals.map { |id, value| [labels[id]&.name || "—", value] }
        end
        private_class_method :line_item_group

        # --- shared helpers ---

        def base_relation(validated)
          entry = validated.entry
          rel   = entry[:model].all
          rel   = entry[:scope].call(rel) if entry[:scope]
          rel   = rel.where(entry[:date_column] => validated.date_range) if validated.date_range
          validated.filters.each { |f| rel = apply_filter(rel, f) }
          rel
        end
        private_class_method :base_relation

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

        # A String column is a SQL expression (e.g. avg_duration) — wrap it.
        def aggregate(rel, validated)
          func, column = validated.entry[:aggregates].fetch(validated.metric)
          return rel.count if func == :count

          column = Arel.sql(column) if column.is_a?(String)
          rel.public_send(func, column)
        end
        private_class_method :aggregate

        # Sort on raw values BEFORE money formatting, then cap and format.
        def finalize(groups, validated)
          ordered = case validated.order
                    when :value_desc then groups.sort_by { |_, v| -v.to_f }
                    when :value_asc then groups.sort_by { |_, v| v.to_f }
                    when :key then groups.sort_by { |k, _| k.to_s }
                    else groups
                    end

          money = validated.entry[:money].include?(validated.metric)
          curr  = currency
          rows  = ordered.first(validated.limit).map do |key, value|
            [key.to_s, money ? Money.new(value.to_i, curr).format : value]
          end

          {
            metric: validated.metric,
            group_key: validated.group_key,
            groups: rows,
            truncated: ordered.size > validated.limit,
            recorded_at: Time.current.iso8601
          }
        end
        private_class_method :finalize

        def currency
          Organization.current.currency.presence || "PHP"
        end
        private_class_method :currency
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec — expect all green**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze/runner_spec.rb`
Expected: PASS (12 examples). Then run the whole folder:
`rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze/`
Expected: PASS.

- [ ] **Step 5: Rubocop, then commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/analyze/runner.rb spec/domains/re_act/agents/tools/analyze/runner_spec.rb
rtk git add app/domains/re_act/agents/tools/analyze/runner.rb spec/domains/re_act/agents/tools/analyze/runner_spec.rb
rtk git commit -m "✨ ReAct analyze Runner: group strategies, tenant-tz buckets, money"
```

---

### Task 4: Rebuild the `ReAct::Tools::Analyze` shell

**Files:**
- Modify (full rewrite in place): `app/domains/re_act/agents/tools/analyze.rb` — currently the `Assistant::Analytics` delegator
- Modify (full rewrite in place): `spec/domains/re_act/agents/tools/analyze_spec.rb`

**Interfaces:**
- Consumes: `Registry.fetch/model_keys` (Task 1), `Spec.call(entry:, ...) -> Result` and `Spec::DATE_OPS`/`Spec::PRESETS` (Task 2), `Runner.call(validated) -> Hash` (Task 3), `Domain::Ports::Tool` contract (existing).
- Produces: `Analyze.new(models: Array<String>)`; `#call` returns `Success(String)` (CSV) or `Failure[:tool_error, String]`. Task 5 constructs `Tools::Analyze.new(models: %w[orders invoices customers sessions])`.

- [ ] **Step 1: Rewrite the tool spec (failing first)**

Replace the ENTIRE content of `spec/domains/re_act/agents/tools/analyze_spec.rb` with:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Analyze do
  include Dry::Monads[:result]

  let(:tool) { described_class.new(models: %w[orders sessions]) }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "analytics", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  it "raises at construction for an unknown model" do
    expect { described_class.new(models: %w[orders cashiers]) }
      .to raise_error(ArgumentError, /cashiers/)
  end

  describe "#description" do
    it "documents metrics, groups, and filters with live enum values" do
      expect(tool.description).to include("revenue (money)")
      expect(tool.description).to include("group_by: status, day, hour, provider, service, product")
      expect(tool.description)
        .to include("draft|pending|confirmed|in_progress|checking_out|completed|cancelled|refunded")
      expect(tool.description).to include("customer (eq; customer name or code)")
      expect(tool.description).to include("today, yesterday, this_week")
    end

    it "does not mention unscoped models or id language" do
      expect(tool.description).not_to include("invoices")
      expect(tool.description).not_to match(/\b(owner_id|customer_id|attendant_id|internal id)\b/)
    end
  end

  describe "#schema" do
    it "requires model for a multi-model scope" do
      expect(tool.schema.keys)
        .to contain_exactly(:model, :metric, :group_by, :filters, :date_range, :order, :limit)
      expect(tool.schema[:model][:required]).to be(true)
    end

    it "leaves model optional for a single-model scope" do
      single = described_class.new(models: %w[orders])
      expect(single.schema[:model][:required]).to be_nil
    end
  end

  describe "#call" do
    it "renders a grouped aggregate as CSV with header and footer" do
      create(:commerce_order, status: :completed)

      result = tool.call(context: tool_context, model: "orders", group_by: "status")

      csv   = result.value!
      lines = csv.lines
      expect(lines.first.strip).to eq("status,count")
      expect(csv).to include("completed,1")
      expect(lines.last).to match(/\A# metric count grouped by status \(1 group\), recorded_at /)
    end

    it "renders an ungrouped aggregate as a bare value" do
      create_list(:commerce_order, 3)

      result = tool.call(context: tool_context, model: "orders")

      expect(result.value!).to match(/\Acount\n3\n# metric count, recorded_at /)
    end

    it "quotes money values in the CSV" do
      create(:commerce_order).update_columns(total_cents: 150_000)

      result = tool.call(context: tool_context, model: "orders", metric: "revenue", group_by: "status")

      expect(result.value!).to include("\"#{Money.new(150_000, "PHP").format}\"")
    end

    it "returns the empty-groups message instead of headerless CSV" do
      result = tool.call(context: tool_context, model: "orders", group_by: "status")

      expect(result.value!).to match(/\Ano groups\. recorded_at /)
    end

    it "rejects a model outside the whitelist with a corrective error" do
      result = tool.call(context: tool_context, model: "invoices")

      expect(result).to eq(Failure[:tool_error,
        'model "invoices" not available to this agent; available: orders, sessions'])
    end

    it "defaults to the first scoped model when model is omitted on a single-model tool" do
      create(:commerce_order)
      single = described_class.new(models: %w[orders])

      result = single.call(context: tool_context)

      expect(result.value!).to match(/\Acount\n1\n/)
    end

    it "passes Spec errors through as corrective observations" do
      result = tool.call(context: tool_context, model: "orders", metric: "profit")

      expect(result.failure[0]).to eq(:tool_error)
      expect(result.failure[1]).to include("unknown metric")
    end

    it "wraps unexpected runtime failures" do
      allow(ReAct::Tools::Analyze::Runner).to receive(:call).and_raise(StandardError, "boom")

      result = tool.call(context: tool_context, model: "orders")

      expect(result).to eq(Failure[:tool_error, "analyze failed: boom"])
    end
  end
end
```

- [ ] **Step 2: Run it to make sure it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze_spec.rb`
Expected: FAIL — old shell has no `models:` kwarg (`ArgumentError: unknown keyword`), old description/call behavior asserted false.

- [ ] **Step 3: Rewrite the shell**

Replace the ENTIRE content of `app/domains/re_act/agents/tools/analyze.rb` with:

```ruby
# frozen_string_literal: true

require "csv"

module ReAct
  module Tools
    # Read-only, aggregation-only analytics scoped per agent to a whitelist of
    # Registry models — the aggregation twin of Tools::Query. Own registry
    # inside ReAct: zero Assistant::Analytics coupling. The description is
    # auto-generated from the registry (metrics with money marking, group_by
    # dimensions, filters with live enum values); person filters take names or
    # #-codes, never ids; output is CSV with a metadata footer. Records
    # listings belong to Tools::Query. See
    # docs/superpowers/specs/2026-07-10-react-analyze-aggregation-tool-design.md.
    class Analyze < Domain::Ports::Tool
      include Dry::Monads[:result]

      def initialize(models:)
        unknown = models - Registry.model_keys
        raise ArgumentError, "unknown analyze model(s): #{unknown.join(", ")}" if unknown.any?

        @models = models.map(&:to_s).freeze
        super()
      end

      def name = "analyze"

      def description
        @description ||= <<~DESC
          Read-only aggregation (counts/sums/averages as CSV, groups capped). Never invents numbers.
          Records listings are the query tool's job — this tool only aggregates.
          model: #{@models.join("|")}
          #{@models.map { |key| model_block(key) }.join("\n")}
        DESC
      end

      def schema
        model_param            = {type: :string, description: "one of: #{@models.join(", ")}"}
        model_param[:required] = true if @models.size > 1
        {
          model: model_param,
          metric: {type: :string, description: "aggregate alias; default count"},
          group_by: {type: :string, description: "dimension to group by"},
          filters: {type: :string, description: "JSON array of {col,op,value}"},
          date_range: {type: :string, description: "preset name or {from,to} JSON"},
          order: {type: :string, description: '"value desc" or "value asc"'},
          limit: {type: :integer, description: "group cap (capped server-side)"}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument, Metrics/ParameterLists
      def call(context:, model: nil, metric: nil, group_by: nil, filters: nil, date_range: nil,
               order: nil, limit: nil)
        key = model.presence || @models.first
        unless @models.include?(key.to_s)
          return Failure[:tool_error,
            "model #{key.to_s.inspect} not available to this agent; available: #{@models.join(", ")}"]
        end

        entry  = Registry.fetch(key)
        result = Spec.call(entry:, metric:, group_by:, filters:, date_range:, order:, limit:)
        return Failure[:tool_error, result.error[:detail]] if result.error

        Success(render_csv(Runner.call(result.query)))
      rescue => e
        Rails.logger.warn("[ReAct::Tools::Analyze] #{e.class}: #{e.message}")
        Failure[:tool_error, "analyze failed: #{e.message}"]
      end
      # rubocop:enable Lint/UnusedMethodArgument, Metrics/ParameterLists

      private

      def model_block(key)
        entry   = Registry.fetch(key)
        metrics = entry[:aggregates].keys.map do |a|
          entry[:money].include?(a) ? "#{a} (money)" : a
        end
        block = ["#{key} — metrics: #{metrics.join(", ")};"]
        block << "  group_by: #{entry[:groups].keys.join(", ")};"
        block << "  filters: #{entry[:filters].map { |col, fdef| filter_doc(entry, col, fdef) }.join(", ")}."
        block << "  date_range presets: #{Spec::PRESETS.keys.join(", ")}, or {\"from\",\"to\"} JSON."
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

      def render_csv(result)
        return "no groups. recorded_at #{result[:recorded_at]}" if result[:groups].empty?

        result[:group_key] ? grouped_csv(result) : ungrouped_csv(result)
      end

      def ungrouped_csv(result)
        value = result[:groups].first.last
        "#{result[:metric]}\n#{value}\n# metric #{result[:metric]}, recorded_at #{result[:recorded_at]}"
      end

      def grouped_csv(result)
        csv = CSV.generate do |out|
          out << [result[:group_key], result[:metric]]
          result[:groups].each { |row| out << row }
        end
        count   = result[:groups].size
        footer  = "# metric #{result[:metric]} grouped by #{result[:group_key]} " \
                  "(#{count} #{count == 1 ? "group" : "groups"})"
        footer += " (more groups exist — narrow filters or raise limit)" if result[:truncated]
        "#{csv}#{footer}, recorded_at #{result[:recorded_at]}"
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec — expect all green, plus the folder**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze_spec.rb spec/domains/re_act/agents/tools/analyze/`
Expected: PASS. NOTE: `spec/domains/re_act/agents/analytics_agent_spec.rb` — and ANY spec that loads the agent registry (the agent's class body calls `Tools::Analyze.new` without `models:`, which now raises at load) — will FAIL until Task 5 rewires the agent. That is Task 5's job; do NOT fix the agent here, and do NOT run the full re_act suite as this task's gate — the tool folder specs above are the gate.

- [ ] **Step 5: Rubocop, then commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/tools/analyze.rb spec/domains/re_act/agents/tools/analyze_spec.rb
rtk git add app/domains/re_act/agents/tools/analyze.rb spec/domains/re_act/agents/tools/analyze_spec.rb
rtk git commit -m "♻️ Rebuild ReAct analyze shell: own engine, CSV, no Assistant::Analytics"
```

---

### Task 5: Rewire `AnalyticsAgent` + docs

**Files:**
- Modify: `app/domains/re_act/agents/analytics_agent.rb`
- Modify: `spec/domains/re_act/agents/analytics_agent_spec.rb`
- Modify: `app/domains/re_act/ARCHITECTURE.md`
- Modify: `docs/superpowers/specs/2026-07-10-scoped-query-tool-design.md` (one sentence, see Step 5)

**Interfaces:**
- Consumes: `Tools::Analyze.new(models:)` (Task 4), `Tools::Query.new(models:)` (existing).
- Produces: nothing downstream — terminal wiring task.

- [ ] **Step 1: Update the agent spec (failing first)**

In `spec/domains/re_act/agents/analytics_agent_spec.rb`, replace the tools assertion line:

```ruby
    expect(config.tools.map(&:name)).to contain_exactly("analyze")
```

with:

```ruby
    expect(config.tools.map(&:name)).to contain_exactly("analyze", "query")
```

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/analytics_agent_spec.rb`
Expected: FAIL (agent still constructs `Tools::Analyze.new` without `models:` → ArgumentError at load, or tools mismatch).

- [ ] **Step 2: Rewire the agent**

Replace the ENTIRE content of `app/domains/re_act/agents/analytics_agent.rb` with:

```ruby
# frozen_string_literal: true

module ReAct
  class AnalyticsAgent < Agents::Base
    agent_name "analytics"
    description "Operational analytics and reporting — revenue, counts, trends, rankings over " \
                "orders/invoices/sessions/customers."
    model "mistral-large-latest"

    role <<~ROLE
      You are the Care Connect analytics specialist. You answer operational and
      reporting questions using the analyze tool (aggregates) and the query tool
      (record listings) — you never compute or invent a number yourself.

      ## Choosing the tool
      - Numbers, totals, trends, rankings, "how many" → analyze.
      - "List/show the actual records" → query.

      ## Using analyze
      - Aggregates: "revenue this week" → analyze(model:"orders", metric:"revenue", date_range:"this_week").
      - Rankings: "top services by revenue" → analyze(model:"orders", metric:"revenue", group_by:"service", order:"value desc").
      - A per-entity trend needs a filter AND a group_by together: filter to ONE entity,
        group the rest (e.g. one provider's day-by-day session count:
        analyze(model:"sessions", group_by:"day", filters:'[{"col":"provider","value":"#P-ABC"}]')).
      - Person filters take a customer/provider name or #-code — never an internal id.
      - Anchor every relative range to the result's recorded_at timestamp — never guess
        the year. Prefer presets ("this_week", "last_week", "this_month", "last_month")
        over an explicit {from,to} range.

      ## Common report buckets
      - Customers waiting in today's queue → analyze(model:"sessions", metric:"count",
        filters:'[{"col":"status","op":"eq","value":"upcoming"}]').
      - Walk-ins today (queued, in-session, or finished today — excludes future "tentative"
        bookings) → analyze(model:"sessions", metric:"count", date_range:"today",
        filters:'[{"col":"status","op":"in","value":["upcoming","in_session","occured"]}]').
      - New customers today → analyze(model:"customers", metric:"count", date_range:"today")
        — no filter needed, date_range alone scopes to customers created today.
      - A "full report"/"how's today going" request needs all of the buckets it asks for —
        call analyze once per bucket before answering, never skip one to save a step.

      ## Rules
      - If a tool returns an error, refine the query or say you can't break it down
        that way — never invent a number to fill the gap.
      - Report only what the tools return. Lead with the answer; keep it concise.

      NOTE (out of scope for now, tracked for later): this agent does not yet produce
      chart data — that requires an output_schema once a host UI consumes ReAct
      envelopes (see docs/superpowers/specs/2026-07-06-re-act-assistant-agents-design.md).
    ROLE

    elicitation ReAct::Elicitation::ZERO_BUDGET

    tool Tools::Analyze.new(models: %w[orders invoices customers sessions])
    tool Tools::Query.new(models: %w[sessions customers orders providers])

    # 6, not 4: each parallel tool call in one turn counts as its own action
    # (Trajectory#action_count counts tool calls, not turns) — a multi-bucket
    # report legitimately spends 4 actions on the buckets themselves before the
    # model ever gets a turn to compose the final synthesized answer.
    policy max_steps: 6
  end
end
```

- [ ] **Step 3: Run the agent spec — expect green, then the whole re_act suite**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/analytics_agent_spec.rb`
Expected: PASS.
Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/`
Expected: PASS except the known pre-existing failure `spec/domains/re_act/jobs/chat_job_spec.rb:75` (predates this plan; do not fix). Also grep for stragglers:
`rtk grep -rn "Assistant::Analytics" app/domains/re_act/` → must return no matches.

- [ ] **Step 4: Update ARCHITECTURE.md**

In `app/domains/re_act/ARCHITECTURE.md`, inside the `## The query tool (records-listing)` section, replace the sentence:

```
This is deliberately narrower than `AnalyticsAgent`'s
`Tools::Analyze`, which owns aggregates/metrics/group_by — `query` is
records-only.
```

with:

```
Its aggregation twin `Tools::Analyze` owns aggregates/metrics/group_by —
`query` is records-only.
```

Then add this new section immediately AFTER the query tool section:

```markdown
## The `analyze` tool (aggregation)

`ReAct::Tools::Analyze` (`agents/tools/analyze.rb`, plus
`analyze/{registry,spec,runner}.rb`) is the query tool's aggregation twin:
read-only counts/sums/averages with group_by dimensions, backed by its own
registry — zero coupling to `Assistant::Analytics` (the delegator it
replaced). Registry models: `orders`, `invoices`, `customers`, `sessions`.
Same composable `Analyze.new(models: %w[...])` whitelist, same person-filter
rules (name or `#`-code via the shared `Query::Resolvers`), same CSV output
discipline. Sessions aggregate under the records twin's default scope
(blocking/marker events never inflate counts or avg_duration); customers are
deliberately unscoped so historical anonymous walk-ins count. `belongs_to`
groups are type-pinned so an Organization-owned queue session can't mislabel
as a provider. `AnalyticsAgent` wires both twins: analyze for aggregates,
query for listings.
```

Also scan the rest of ARCHITECTURE.md for stale claims (`rtk grep -n "Analyze\|analytics" app/domains/re_act/ARCHITECTURE.md`) — e.g. an agent-tree line saying AnalyticsAgent has only the analyze tool — and update any found to reflect the two-tool wiring.

- [ ] **Step 5: Update the query tool design doc cross-reference**

In `docs/superpowers/specs/2026-07-10-scoped-query-tool-design.md`, find the sentence containing "deliberately narrower than `AnalyticsAgent`'s `Tools::Analyze`" (§ near "Analytics" / non-goals) and update it to note that `Tools::Analyze` is now the in-domain aggregation twin (rebuilt per docs/superpowers/specs/2026-07-10-react-analyze-aggregation-tool-design.md) rather than an `Assistant::Analytics` delegator. Keep the edit to 1-2 sentences.

- [ ] **Step 6: Rubocop, then commit**

```bash
rtk proxy with-rvm bin/rubocop app/domains/re_act/agents/analytics_agent.rb spec/domains/re_act/agents/analytics_agent_spec.rb
rtk git add app/domains/re_act/agents/analytics_agent.rb spec/domains/re_act/agents/analytics_agent_spec.rb app/domains/re_act/ARCHITECTURE.md docs/superpowers/specs/2026-07-10-scoped-query-tool-design.md
rtk git commit -m "♻️ AnalyticsAgent: wire analyze+query twins, drop Assistant::Analytics"
```
