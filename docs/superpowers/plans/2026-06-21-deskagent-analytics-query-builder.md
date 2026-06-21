# DeskAgent Analytics Query Builder Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the read-only `DeskAgent` a single safe query-builder tool (`analyze`) so staff can ask open-ended analytics and record-investigation questions across 8 core models, with the LLM supplying a structured spec that Ruby/SQL validates and executes.

**Architecture:** One `RubyLLM::Tool` (`Tools::Analyze`) backed by three single-responsibility units — `Analytics::Registry` (per-model whitelist data), `Analytics::Spec` (validate raw params → value object or structured error), `Analytics::Query` (build a read-only ActiveRecord relation, execute, format). The `:report` classifier category is renamed to `:analytics`; the four existing today-scoped report tools are kept for the canonical daily report.

**Tech Stack:** Ruby 3.3.7, Rails, RSpec + FactoryBot, RubyLLM 1.14.1 (DeepSeek v4 Pro for DeskAgent), `money-rails`, Apartment multi-tenancy.

## Global Constraints

- Run every Ruby command via RVM: prefix with `with-rvm` (e.g. `with-rvm bundle exec rspec ...`).
- Tests run in the always-active `acme-test-01` tenant; factories save directly into it.
- **Read-only:** `Analytics::Query` only builds `where/group/select/order/limit` + aggregate relations. It never calls a persistence method. `Tools::Analyze.read? == true`, `write? == false`.
- **No raw SQL from the LLM:** every model key, column, operator, aggregate, group, and join is validated against `Analytics::Registry`. Unknown input → `{ error: :invalid_query, detail: ... }`, never executed.
- **Indexed filters only:** a filter column may be declared in the registry only if it has a backing index in `db/schema.rb`. An automated spec asserts this.
- **No bulk PII:** `:records` projections expose only codes/names/statuses/dates/money — never raw email, phone, birth_date, or address. PII stays with the existing `find_*` lookup tools.
- **Caps:** `RECORD_CAP = 25`, `GROUP_CAP = 50`.
- Freeze constant values; prefer symbols for hash/keyword defaults (project style).
- Money is formatted via `Money.new(cents, currency)` using `Organization.current` currency; never hardcode a currency symbol.
- Models with an indexed date column (time axis): `customers` (`created_at`), `sessions` (`starts_at`), `orders` (`created_at`), `invoices` (`created_at`), `cashiers` (`created_at`). Models WITHOUT one — `providers`, `services`, `products` — support neither `date_range` nor `day`/`hour` groups.
- Run `with-rvm bundle exec rubocop` on changed files and fix offenses before each commit.
- Do NOT commit unless executing under an approval that permits it; otherwise stage and let the user commit. (Project rule: no auto-commit.) Steps below show the commit command for completeness — only run it when commits are authorized for the session.

---

## File Structure

**New files**
- `app/domains/assistant/services/analytics/registry.rb` — per-model whitelist (data only).
- `app/domains/assistant/services/analytics/spec.rb` — validation + parse → `Spec::Query` value object or `Spec::Error`.
- `app/domains/assistant/services/analytics/query.rb` — execute a valid spec, format output.
- `app/domains/assistant/services/tools/analyze.rb` — `RubyLLM::Tool` plumbing.
- `spec/domains/assistant/analytics/registry_spec.rb`
- `spec/domains/assistant/analytics/spec_spec.rb`
- `spec/domains/assistant/analytics/query_spec.rb`
- `spec/domains/assistant/tools/analyze_spec.rb`

**Modified files**
- `app/domains/assistant/services/tool_registry.rb` — register `analyze`.
- `app/domains/assistant/services/category_classifier.rb` — `:report` → `:analytics`.
- `app/domains/assistant/services/centroid_classifier.rb` — `INTENT_CATEGORIES` rename.
- `app/domains/assistant/services/category_centroids.rb` — `EXAMPLES` key + examples.
- `app/domains/assistant/services/orchestrator.rb` — `run_pipeline` lane list.
- `app/domains/assistant/services/desk_agent.rb` — Analytics instructions.
- `spec/domains/assistant/category_classifier_spec.rb`, `desk_agent_spec.rb` — update for rename + new tool.

---

## Task 1: Analytics::Registry (per-model whitelist + index assertion)

**Files:**
- Create: `app/domains/assistant/services/analytics/registry.rb`
- Test: `spec/domains/assistant/analytics/registry_spec.rb`

**Interfaces:**
- Produces:
  - `Assistant::Analytics::Registry.fetch(key)` → config Hash or `nil` (key is a String/Symbol model key).
  - `Assistant::Analytics::Registry.model_keys` → `Array<String>`.
  - `Assistant::Analytics::Registry::MODELS` → frozen Hash. Each value Hash has keys:
    `:model` (AR class), `:date_column` (Symbol|nil), `:aggregates` (`{ "alias" => [func_sym, col_sym_or_nil] }`),
    `:money` (`Array<String>` of aggregate aliases formatted as Money), `:groups` (`{ "key" => GroupDef }`),
    `:filters` (`{ "key" => { column: Symbol, kind: Symbol } }`, kind ∈ `:enum|:date|:id|:presence`),
    `:projection` (`->(record) { Hash }`).
  - GroupDef shapes consumed by Task 4/5:
    `{ type: :column, sql: String }`, `{ type: :time, unit: :day|:hour }`,
    `{ type: :belongs_to, fk: String, resolve: ->(ids){ Hash id=>record }, label: ->(record){ String } }`,
    `{ type: :line_item, item_type: String }` (orders only).

- [ ] **Step 1: Write the failing test**

```ruby
# spec/domains/assistant/analytics/registry_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Analytics::Registry do
  it "exposes the eight model keys" do
    expect(described_class.model_keys).to contain_exactly(
      "customers", "providers", "sessions", "orders",
      "invoices", "cashiers", "services", "products"
    )
  end

  it "returns nil for an unknown key" do
    expect(described_class.fetch("accounts")).to be_nil
  end

  it "fetches a config with the required shape" do
    config = described_class.fetch("orders")
    expect(config[:model]).to eq(Commerce::Order)
    expect(config[:date_column]).to eq(:created_at)
    expect(config[:aggregates]).to include("count" => [:count, nil])
    expect(config[:projection]).to respond_to(:call)
  end

  it "gives no date axis to providers, services, products" do
    %w[providers services products].each do |key|
      expect(described_class.fetch(key)[:date_column]).to be_nil
    end
  end

  # Guard: every declared filter column must be backed by a DB index.
  it "only declares index-backed filter columns" do
    described_class::MODELS.each do |key, config|
      table   = config[:model].table_name
      indexed = ActiveRecord::Base.connection.indexes(table).flat_map(&:columns).map(&:to_s)
      indexed << config[:model].primary_key.to_s
      config[:filters].each_value do |f|
        expect(indexed).to include(f[:column].to_s),
          "#{key}: filter column #{f[:column]} is not indexed on #{table}"
      end
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/analytics/registry_spec.rb`
Expected: FAIL — `uninitialized constant Assistant::Analytics::Registry`.

- [ ] **Step 3: Write the registry**

```ruby
# app/domains/assistant/services/analytics/registry.rb
# frozen_string_literal: true

module Assistant
  module Analytics
    # Per-model whitelist. Pure data — no execution. Every column referenced in
    # :filters is index-backed (asserted by registry_spec). Models without an
    # indexed date column have date_column: nil and no :time groups.
    module Registry
      module_function

      PATRONAGE_SQL = "CASE WHEN email IS NULL AND msisdn IS NULL THEN 'walkin' ELSE 'regular' END"

      PROVIDER_RESOLVER = ->(ids) { Provider::Profile.where(id: ids.compact).index_by(&:id) }
      PROVIDER_LABEL    = ->(rec) { rec&.code || "—" }

      MODELS = {
        "orders" => {
          model: Commerce::Order,
          date_column: :created_at,
          aggregates: {
            "count"     => [:count, nil],
            "revenue"   => [:sum, :total_cents],
            "avg_total" => [:average, :total_cents]
          },
          money: %w[revenue avg_total],
          groups: {
            "status"    => { type: :column, sql: "status" },
            "day"       => { type: :time, unit: :day },
            "hour"      => { type: :time, unit: :hour },
            "attendant" => { type: :belongs_to, fk: "attendant_id", resolve: PROVIDER_RESOLVER, label: PROVIDER_LABEL },
            "service"   => { type: :line_item, item_type: "Catalog::Service" },
            "product"   => { type: :line_item, item_type: "Catalog::Product" }
          },
          filters: {
            "status"       => { column: :status, kind: :enum },
            "created_at"   => { column: :created_at, kind: :date },
            "attendant_id" => { column: :attendant_id, kind: :id },
            "customer_id"  => { column: :customer_id, kind: :id },
            "cashier_id"   => { column: :cashier_id, kind: :id }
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
            "status"    => { type: :column, sql: "status" },
            "direction" => { type: :column, sql: "direction" },
            "day"       => { type: :time, unit: :day }
          },
          filters: {
            "status"       => { column: :status, kind: :enum },
            "direction"    => { column: :direction, kind: :enum },
            "created_at"   => { column: :created_at, kind: :date },
            "recipient_id" => { column: :recipient_id, kind: :id },
            "cashier_id"   => { column: :cashier_id, kind: :id }
          },
          projection: lambda { |i|
            {
              code: i.hashid,
              receipt_number: i.receipt_number,
              status: i.status,
              direction: i.direction,
              total: i.total.format,
              recipient_name: i.recipient.try(:full_name)
            }
          }
        },
        "cashiers" => {
          model: Commerce::Cashier,
          date_column: :created_at,
          aggregates: { "count" => [:count, nil] },
          money: [],
          groups: {
            "state" => { type: :column, sql: "state" },
            "day"   => { type: :time, unit: :day }
          },
          filters: {
            "state"      => { column: :state, kind: :enum },
            "created_at" => { column: :created_at, kind: :date },
            "account_id" => { column: :account_id, kind: :id }
          },
          projection: lambda { |c|
            {
              code: c.hashid,
              name: c.name,
              state: c.state,
              opening_cash: c.opening_cash.format,
              orders_total: c.orders_total.format,
              invoices_total: c.invoices_total.format,
              opened_at: c.opened_at&.iso8601
            }
          }
        },
        "sessions" => {
          model: Calendar::Event,
          date_column: :starts_at,
          aggregates: {
            "count"        => [:count, nil],
            "avg_duration" => [:average, :duration]
          },
          money: [],
          groups: {
            "status"   => { type: :column, sql: "status" },
            "day"      => { type: :time, unit: :day },
            "hour"     => { type: :time, unit: :hour },
            "provider" => { type: :belongs_to, fk: "owner_id", resolve: PROVIDER_RESOLVER, label: PROVIDER_LABEL }
          },
          filters: {
            "status"      => { column: :status, kind: :enum },
            "starts_at"   => { column: :starts_at, kind: :date },
            "list_date"   => { column: :list_date, kind: :date },
            "owner_id"    => { column: :owner_id, kind: :id },
            "customer_id" => { column: :customer_id, kind: :id }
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
          aggregates: { "count" => [:count, nil] },
          money: [],
          groups: {
            "day"       => { type: :time, unit: :day },
            "patronage" => { type: :column, sql: PATRONAGE_SQL }
          },
          filters: {
            "created_at" => { column: :created_at, kind: :date },
            "email"      => { column: :email, kind: :presence },
            "msisdn"     => { column: :msisdn, kind: :presence }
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
          aggregates: { "count" => [:count, nil] },
          money: [],
          groups: { "status" => { type: :column, sql: "status" } },
          filters: { "status" => { column: :status, kind: :enum } },
          projection: lambda { |p|
            { code: p.code, full_name: p.full_name, status: p.status, availability: p.availability }
          }
        },
        "services" => {
          model: Catalog::Service,
          date_column: nil,
          aggregates: { "count" => [:count, nil] },
          money: [],
          groups: { "status" => { type: :column, sql: "status" } },
          filters: { "status" => { column: :status, kind: :enum } },
          projection: lambda { |s|
            { code: s.code, name: s.name, price: s.price.format, status: s.status }
          }
        },
        "products" => {
          model: Catalog::Product,
          date_column: nil,
          aggregates: { "count" => [:count, nil] },
          money: [],
          groups: { "status" => { type: :column, sql: "status" } },
          filters: { "status" => { column: :status, kind: :enum } },
          projection: lambda { |p|
            { code: p.hashid, name: p.name, price: p.price.format, status: p.status }
          }
        }
      }.freeze

      def fetch(key) = MODELS[key.to_s]

      def model_keys = MODELS.keys
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/analytics/registry_spec.rb`
Expected: PASS (all examples, including the index-assertion guard).

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/analytics/registry.rb
git add app/domains/assistant/services/analytics/registry.rb spec/domains/assistant/analytics/registry_spec.rb
git commit -m "✨ Add Analytics::Registry whitelist for query builder"
```

---

## Task 2: Analytics::Spec (validate raw params → value object or error)

**Files:**
- Create: `app/domains/assistant/services/analytics/spec.rb`
- Test: `spec/domains/assistant/analytics/spec_spec.rb`

**Interfaces:**
- Consumes: `Analytics::Registry.fetch`.
- Produces:
  - `Assistant::Analytics::Spec.call(model:, mode:, metric:, group_by:, filters:, date_range:, order:, limit:)` →
    `Result` (a `Struct` with `.error` and `.query`). On failure `.error` is `{ code: :invalid_query, detail: String }` and `.query` is `nil`. On success `.error` is `nil` and `.query` is a `Query` value object.
  - `Spec::Query` (`Struct`) fields: `:config` (registry hash), `:mode` (`:aggregate|:records`), `:metric_alias` (String|nil),
    `:group_key` (String|nil), `:group_def` (Hash|nil), `:filters` (`Array<{ def:, op:, value: }>`),
    `:date_range` (`Range|nil`), `:order` (`:value_desc|:value_asc|:key|nil`), `:limit` (Integer).
  - Constants: `Spec::RECORD_CAP = 25`, `Spec::GROUP_CAP = 50`.
- All raw inputs are Strings except `filters`/`date_range` which arrive as JSON Strings (parsed here). Any nil/blank optional arg is allowed.

- [ ] **Step 1: Write the failing test**

```ruby
# spec/domains/assistant/analytics/spec_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Analytics::Spec do
  def call(**opts) = described_class.call(**{ model: "orders" }.merge(opts))

  it "rejects an unknown model" do
    result = call(model: "accounts")
    expect(result.query).to be_nil
    expect(result.error[:code]).to eq(:invalid_query)
    expect(result.error[:detail]).to match(/model/i)
  end

  it "rejects an unknown aggregate alias" do
    result = call(metric: "sum:secret_cents")
    expect(result.error[:detail]).to match(/metric/i)
  end

  it "rejects an unknown group_by" do
    result = call(group_by: "wormhole")
    expect(result.error[:detail]).to match(/group/i)
  end

  it "rejects a non-whitelisted filter column" do
    result = call(filters: '[{"col":"secret","op":"eq","value":"x"}]')
    expect(result.error[:detail]).to match(/filter/i)
  end

  it "rejects a date_range on a model without a date column" do
    result = call(model: "providers", date_range: "this_week")
    expect(result.error[:detail]).to match(/date/i)
  end

  it "rejects a day group on a model without a date column" do
    result = call(model: "services", group_by: "day")
    expect(result.error[:detail]).to match(/group/i)
  end

  it "builds a valid aggregate query and resolves a date preset to a Range" do
    result = call(metric: "revenue", group_by: "status", date_range: "today")
    expect(result.error).to be_nil
    q = result.query
    expect(q.mode).to eq(:aggregate)
    expect(q.metric_alias).to eq("revenue")
    expect(q.group_key).to eq("status")
    expect(q.date_range).to be_a(Range)
    expect(q.limit).to eq(described_class::GROUP_CAP)
  end

  it "caps an over-large limit and defaults records mode limit" do
    result = call(mode: "records", limit: "9999")
    expect(result.query.mode).to eq(:records)
    expect(result.query.limit).to eq(described_class::RECORD_CAP)
  end

  it "parses an explicit date_range" do
    result = call(date_range: '{"from":"2026-05-01","to":"2026-05-31"}')
    expect(result.query.date_range.begin.to_date).to eq(Date.new(2026, 5, 1))
    expect(result.query.date_range.end.to_date).to eq(Date.new(2026, 5, 31))
  end

  it "returns invalid_query on malformed filters JSON" do
    result = call(filters: "not json")
    expect(result.error[:code]).to eq(:invalid_query)
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/analytics/spec_spec.rb`
Expected: FAIL — `uninitialized constant Assistant::Analytics::Spec`.

- [ ] **Step 3: Write the spec validator**

```ruby
# app/domains/assistant/services/analytics/spec.rb
# frozen_string_literal: true

module Assistant
  module Analytics
    # Validates raw LLM params against the Registry and produces a Query value
    # object, or a structured {code: :invalid_query, detail:} error. No DB access.
    module Spec
      module_function

      RECORD_CAP = 25
      GROUP_CAP  = 50

      VALID_OPS   = %w[eq in gt lt gte lte between not_null].freeze
      DATE_OPS    = %w[gt lt gte lte between].freeze
      PRESENCE_OP = "not_null"

      Result = Struct.new(:query, :error)
      Query  = Struct.new(
        :config, :mode, :metric_alias, :group_key, :group_def,
        :filters, :date_range, :order, :limit, keyword_init: true
      )

      PRESETS = {
        "today"        => -> { Time.zone.now.beginning_of_day..Time.zone.now.end_of_day },
        "yesterday"    => -> { 1.day.ago.beginning_of_day..1.day.ago.end_of_day },
        "this_week"    => -> { Time.zone.now.beginning_of_week..Time.zone.now.end_of_week },
        "last_week"    => -> { 1.week.ago.beginning_of_week..1.week.ago.end_of_week },
        "this_month"   => -> { Time.zone.now.beginning_of_month..Time.zone.now.end_of_month },
        "last_month"   => -> { 1.month.ago.beginning_of_month..1.month.ago.end_of_month },
        "last_7_days"  => -> { 7.days.ago.beginning_of_day..Time.zone.now.end_of_day },
        "last_30_days" => -> { 30.days.ago.beginning_of_day..Time.zone.now.end_of_day }
      }.freeze

      def call(model:, mode: "aggregate", metric: nil, group_by: nil, filters: nil, date_range: nil, order: nil, limit: nil)
        config = Registry.fetch(model)
        return fail!("unknown model #{model.inspect}") if config.nil?

        mode_sym = mode.to_s == "records" ? :records : :aggregate

        metric_alias = resolve_metric(config, metric, mode_sym)
        return metric_alias if metric_alias.is_a?(Result)

        group = resolve_group(config, group_by)
        return group if group.is_a?(Result)

        parsed_filters = parse_filters(config, filters)
        return parsed_filters if parsed_filters.is_a?(Result)

        range = parse_date_range(config, date_range)
        return range if range.is_a?(Result)

        Result.new(
          Query.new(
            config: config,
            mode: mode_sym,
            metric_alias: metric_alias,
            group_key: group&.first,
            group_def: group&.last,
            filters: parsed_filters,
            date_range: range,
            order: resolve_order(order),
            limit: resolve_limit(mode_sym, limit)
          ),
          nil
        )
      rescue StandardError => e
        fail!(e.message)
      end

      def fail!(detail)
        Result.new(nil, { code: :invalid_query, detail: detail })
      end
      private_class_method :fail!

      def resolve_metric(config, metric, mode_sym)
        return nil if mode_sym == :records
        return "count" if metric.blank?

        alias_name = metric.to_s.split(":").first
        return fail!("unknown metric #{metric.inspect}") unless config[:aggregates].key?(alias_name)

        alias_name
      end
      private_class_method :resolve_metric

      def resolve_group(config, group_by)
        return nil if group_by.blank?

        gdef = config[:groups][group_by.to_s]
        return fail!("unknown group_by #{group_by.inspect}") if gdef.nil?
        return fail!("group_by #{group_by.inspect} needs a date column") if gdef[:type] == :time && config[:date_column].nil?

        [group_by.to_s, gdef]
      end
      private_class_method :resolve_group

      def parse_filters(config, filters)
        return [] if filters.blank?

        raw = filters.is_a?(String) ? JSON.parse(filters) : filters
        Array(raw).map do |f|
          key = (f["col"] || f[:col]).to_s
          fdef = config[:filters][key]
          return fail!("unknown filter column #{key.inspect}") if fdef.nil?

          op = (f["op"] || f[:op] || "eq").to_s
          return fail!("invalid operator #{op.inspect}") unless VALID_OPS.include?(op)
          return fail!("operator #{op} not allowed on #{key}") unless op_allowed?(fdef[:kind], op)

          { def: fdef, op: op, value: f["value"] || f[:value] }
        end
      rescue JSON::ParserError => e
        fail!("filters not valid JSON: #{e.message}")
      end
      private_class_method :parse_filters

      def op_allowed?(kind, op)
        case kind
        when :presence then op == PRESENCE_OP
        when :date     then DATE_OPS.include?(op)
        else %w[eq in].include?(op)
        end
      end
      private_class_method :op_allowed?

      def parse_date_range(config, date_range)
        return nil if date_range.blank?
        return fail!("date_range not supported for this model") if config[:date_column].nil?

        if PRESETS.key?(date_range.to_s)
          return PRESETS.fetch(date_range.to_s).call
        end

        parsed = date_range.is_a?(String) ? JSON.parse(date_range) : date_range
        from = Time.zone.parse((parsed["from"] || parsed[:from]).to_s).beginning_of_day
        to   = Time.zone.parse((parsed["to"]   || parsed[:to]).to_s).end_of_day
        from..to
      rescue JSON::ParserError, TypeError, ArgumentError
        fail!("date_range #{date_range.inspect} is not a known preset or {from,to}")
      end
      private_class_method :parse_date_range

      def resolve_order(order)
        case order.to_s
        when "value desc", "value_desc" then :value_desc
        when "value asc", "value_asc"   then :value_asc
        when "" then nil
        else :key
        end
      end
      private_class_method :resolve_order

      def resolve_limit(mode_sym, limit)
        cap       = mode_sym == :records ? RECORD_CAP : GROUP_CAP
        requested = limit.to_i
        return cap if requested <= 0

        [requested, cap].min
      end
      private_class_method :resolve_limit
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/analytics/spec_spec.rb`
Expected: PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/analytics/spec.rb
git add app/domains/assistant/services/analytics/spec.rb spec/domains/assistant/analytics/spec_spec.rb
git commit -m "✨ Add Analytics::Spec query validator"
```

---

## Task 3: Analytics::Query — aggregate + records execution (no line-item groups yet)

**Files:**
- Create: `app/domains/assistant/services/analytics/query.rb`
- Test: `spec/domains/assistant/analytics/query_spec.rb`

**Interfaces:**
- Consumes: `Analytics::Spec::Query` value object.
- Produces: `Assistant::Analytics::Query.call(spec)` → Hash.
  - aggregate mode: `{ metric:, group_by:, groups: [{ key:, value: }], recorded_at: }` — `value` is a money-formatted String when the alias is in `config[:money]`, else a Numeric.
  - records mode: `{ records: [Hash], truncated: Boolean, recorded_at: }`.
- Line-item groups (`type: :line_item`) are added in Task 4; this task raises `NotImplementedError` for them (covered there). All other group types implemented here.

- [ ] **Step 1: Write the failing test**

```ruby
# spec/domains/assistant/analytics/query_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Analytics::Query do
  def spec_for(**opts) = Assistant::Analytics::Spec.call(**opts).query

  describe "aggregate mode" do
    it "counts all rows in a single :all bucket when ungrouped" do
      create(:commerce_order)
      create(:commerce_order)
      result = described_class.call(spec_for(model: "orders", metric: "count"))
      expect(result[:groups]).to eq([{ key: "all", value: 2 }])
      expect(result[:recorded_at]).to be_present
    end

    it "groups order count by status" do
      create(:commerce_order)                 # draft
      create(:commerce_order, :completed)
      result = described_class.call(spec_for(model: "orders", metric: "count", group_by: "status"))
      buckets = result[:groups].to_h { |g| [g[:key], g[:value]] }
      expect(buckets["draft"]).to eq(1)
      expect(buckets["completed"]).to eq(1)
    end

    it "sums money revenue and formats it" do
      create(:commerce_order, :completed).update_columns(total_cents: 100_00)
      result = described_class.call(spec_for(model: "orders", metric: "revenue", filters: '[{"col":"status","op":"eq","value":"completed"}]'))
      expect(result[:groups].first[:value]).to eq(Money.new(100_00, result_currency).format)
    end

    it "applies a date_range and excludes out-of-range rows" do
      create(:commerce_order).update_columns(created_at: 10.days.ago)
      create(:commerce_order)
      result = described_class.call(spec_for(model: "orders", metric: "count", date_range: "today"))
      expect(result[:groups].first[:value]).to eq(1)
    end

    it "resolves a belongs_to group to provider codes" do
      provider = create(:provider_profile)
      create(:commerce_order).update_columns(attendant_type: "Provider::Profile", attendant_id: provider.id)
      result = described_class.call(spec_for(model: "orders", metric: "count", group_by: "attendant"))
      expect(result[:groups].map { |g| g[:key] }).to include(provider.code)
    end

    it "orders buckets by value desc and caps to GROUP_CAP" do
      create(:commerce_order, :completed)
      create(:commerce_order)
      create(:commerce_order)
      result = described_class.call(spec_for(model: "orders", metric: "count", group_by: "status", order: "value desc"))
      values = result[:groups].map { |g| g[:value] }
      expect(values).to eq(values.sort.reverse)
    end
  end

  describe "records mode" do
    it "returns the whitelisted projection with no raw PII" do
      create(:customer_record, name: "Alice Cruz", email: "alice@example.com")
      result = described_class.call(spec_for(model: "customers", mode: "records"))
      row = result[:records].first
      expect(row.keys).to contain_exactly(:code, :full_name, :patronage, :created_at)
      expect(row.values.join).not_to include("alice@example.com")
    end

    it "caps records at RECORD_CAP and flags truncation" do
      create_list(:commerce_order, 26)
      result = described_class.call(spec_for(model: "orders", mode: "records"))
      expect(result[:records].size).to eq(25)
      expect(result[:truncated]).to be true
    end
  end

  def result_currency = Organization.current.currency
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/analytics/query_spec.rb`
Expected: FAIL — `uninitialized constant Assistant::Analytics::Query`.

- [ ] **Step 3: Write the query engine**

```ruby
# app/domains/assistant/services/analytics/query.rb
# frozen_string_literal: true

module Assistant
  module Analytics
    # Executes a validated Spec::Query as a read-only ActiveRecord relation and
    # formats the result. Never persists. Group/aggregate computation is done in
    # SQL; only label resolution and money formatting happen in Ruby.
    module Query
      module_function

      def call(spec)
        spec.mode == :records ? run_records(spec) : run_aggregate(spec)
      end

      def run_aggregate(spec)
        groups = case spec.group_def&.fetch(:type, nil)
                 when nil          then ungrouped(spec)
                 when :column      then column_group(spec)
                 when :time        then time_group(spec)
                 when :belongs_to  then belongs_to_group(spec)
                 when :line_item   then line_item_group(spec)
                 end

        {
          metric: spec.metric_alias,
          group_by: spec.group_key,
          groups: finalize(groups, spec),
          recorded_at: Time.current.iso8601
        }
      end
      private_class_method :run_aggregate

      def run_records(spec)
        rows = base_relation(spec).limit(spec.limit + 1).to_a
        {
          records: rows.first(spec.limit).map { |r| spec.config[:projection].call(r) },
          truncated: rows.size > spec.limit,
          recorded_at: Time.current.iso8601
        }
      end
      private_class_method :run_records

      # --- group strategies (return Array<[key, raw_value]>) ---

      def ungrouped(spec)
        [["all", aggregate(base_relation(spec), spec)]]
      end
      private_class_method :ungrouped

      def column_group(spec)
        base_relation(spec).group(Arel.sql(spec.group_def[:sql])).then { |rel| aggregate(rel, spec) }.to_a
      end
      private_class_method :column_group

      def time_group(spec)
        col  = spec.config[:date_column]
        expr = spec.group_def[:unit] == :hour ? "EXTRACT(HOUR FROM #{col})" : "DATE(#{col})"
        base_relation(spec).group(Arel.sql(expr)).then { |rel| aggregate(rel, spec) }.map { |k, v| [k.to_s, v] }
      end
      private_class_method :time_group

      def belongs_to_group(spec)
        fk      = spec.group_def[:fk]
        counts  = base_relation(spec).group(fk).then { |rel| aggregate(rel, spec) }
        records = spec.group_def[:resolve].call(counts.keys)
        counts.map { |id, value| [spec.group_def[:label].call(records[id]), value] }
      end
      private_class_method :belongs_to_group

      def line_item_group(_spec)
        raise NotImplementedError, "line_item groups are implemented in Task 4"
      end
      private_class_method :line_item_group

      # --- shared helpers ---

      def base_relation(spec)
        rel = spec.config[:model].all
        rel = rel.where(spec.config[:date_column] => spec.date_range) if spec.date_range && spec.config[:date_column]
        spec.filters.each { |f| rel = apply_filter(rel, f) }
        rel
      end
      private_class_method :base_relation

      def apply_filter(rel, filter)
        column = filter[:def][:column]
        case filter[:op]
        when "eq"       then rel.where(column => filter[:value])
        when "in"       then rel.where(column => Array(filter[:value]))
        when "gt"       then rel.where(rel.arel_table[column].gt(filter[:value]))
        when "lt"       then rel.where(rel.arel_table[column].lt(filter[:value]))
        when "gte"      then rel.where(rel.arel_table[column].gteq(filter[:value]))
        when "lte"      then rel.where(rel.arel_table[column].lteq(filter[:value]))
        when "between"  then rel.where(column => Range.new(*Array(filter[:value]).first(2)))
        when "not_null" then filter[:value] == false ? rel.where(column => nil) : rel.where.not(column => nil)
        else rel
        end
      end
      private_class_method :apply_filter

      def aggregate(rel, spec)
        func, column = spec.config[:aggregates].fetch(spec.metric_alias)
        func == :count ? rel.count : rel.public_send(func, column)
      end
      private_class_method :aggregate

      def finalize(groups, spec)
        ordered = case spec.order
                  when :value_desc then groups.sort_by { |_, v| -v.to_f }
                  when :value_asc  then groups.sort_by { |_, v| v.to_f }
                  when :key        then groups.sort_by { |k, _| k.to_s }
                  else groups
                  end

        money = spec.config[:money].include?(spec.metric_alias)
        ordered.first(spec.limit).map do |key, value|
          { key: key.to_s, value: money ? Money.new(value.to_i, currency).format : value }
        end
      end
      private_class_method :finalize

      def currency
        org = Organization.current
        org.respond_to?(:currency) && org.currency.present? ? org.currency : "PHP"
      end
      private_class_method :currency
    end
  end
end
```

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/analytics/query_spec.rb`
Expected: PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/analytics/query.rb
git add app/domains/assistant/services/analytics/query.rb spec/domains/assistant/analytics/query_spec.rb
git commit -m "✨ Add Analytics::Query aggregate + records execution"
```

---

## Task 4: Analytics::Query — line-item groups (top services/products by revenue)

**Files:**
- Modify: `app/domains/assistant/services/analytics/query.rb` (replace `line_item_group`)
- Test: `spec/domains/assistant/analytics/query_spec.rb` (add a context)

**Interfaces:**
- Consumes: `Spec::Query` with `group_def[:type] == :line_item` and `group_def[:item_type]` ∈ `"Catalog::Service" | "Catalog::Product"`; only valid for `model: "orders"`.
- Produces: same aggregate shape. For line-item groups the value is revenue (`SUM(commerce_order_items.amount_cents)`) when `metric == "revenue"`, else line-item `count`. The order-level date_range/filters still scope which orders count (joined via `commerce_order_items.order_id`).

- [ ] **Step 1: Write the failing test (append to query_spec.rb)**

```ruby
  describe "line-item groups" do
    it "ranks services by revenue across completed orders" do
      service = create(:catalog_service, name: "Haircut")
      order   = create(:commerce_order, :completed)
      order.line_items.create!(
        kind: :service, description: "Haircut",
        catalog_item: service, amount_type: :fixed,
        unit_price: Money.new(200_00), unit_qty: 1
      )

      spec   = Assistant::Analytics::Spec.call(model: "orders", metric: "revenue", group_by: "service").query
      result = described_class.call(spec)

      expect(result[:groups].first[:key]).to eq("Haircut")
      expect(result[:groups].first[:value]).to eq(Money.new(200_00, Organization.current.currency).format)
    end

    it "counts service line items when metric is count" do
      service = create(:catalog_service, name: "Massage")
      order   = create(:commerce_order, :completed)
      order.line_items.create!(
        kind: :service, description: "Massage",
        catalog_item: service, amount_type: :fixed,
        unit_price: Money.new(50_00), unit_qty: 1
      )

      spec   = Assistant::Analytics::Spec.call(model: "orders", metric: "count", group_by: "service").query
      result = described_class.call(spec)
      expect(result[:groups].first[:value]).to eq(1)
    end
  end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/analytics/query_spec.rb -e "line-item groups"`
Expected: FAIL — `NotImplementedError: line_item groups are implemented in Task 4`.

- [ ] **Step 3: Replace `line_item_group`**

Replace the body of `line_item_group` in `query.rb` with:

```ruby
      # Revenue/count of order line items of a given catalog type, scoped to the
      # orders selected by the spec (date_range + filters). Joined via order_id.
      def line_item_group(spec)
        order_ids = base_relation(spec).select(:id)
        items     = Commerce::OrderItem
          .where(order_id: order_ids)
          .where(catalog_item_type: spec.group_def[:item_type])

        totals = spec.metric_alias == "revenue" ? items.group(:catalog_item_id).sum(:amount_cents) : items.group(:catalog_item_id).count
        klass  = spec.group_def[:item_type].constantize
        labels = klass.where(id: totals.keys).index_by(&:id)

        totals.map { |id, value| [labels[id]&.name || "—", value] }
      end
      private_class_method :line_item_group
```

> Note: revenue here sums `commerce_order_items.amount_cents`. `finalize` formats it
> as Money because the `revenue` alias is in `orders[:money]`. For `count`,
> `finalize` leaves it numeric.

- [ ] **Step 4: Run test to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/analytics/query_spec.rb`
Expected: PASS (whole file).

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/analytics/query.rb
git add app/domains/assistant/services/analytics/query.rb spec/domains/assistant/analytics/query_spec.rb
git commit -m "✨ Add line-item revenue grouping to Analytics::Query"
```

---

## Task 5: Tools::Analyze + ToolRegistry registration

**Files:**
- Create: `app/domains/assistant/services/tools/analyze.rb`
- Modify: `app/domains/assistant/services/tool_registry.rb` (add to `TOOL_CLASSES`)
- Test: `spec/domains/assistant/tools/analyze_spec.rb`
- Test (modify): `spec/domains/assistant/tool_registry_spec.rb` (if it enumerates tools — verify first)

**Interfaces:**
- Consumes: `Analytics::Spec`, `Analytics::Query`.
- Produces: `Assistant::Tools::Analyze` (`RubyLLM::Tool`, `read? == true`). `#execute(model:, mode: "aggregate", metric: nil, group_by: nil, filters: nil, date_range: nil, order: nil, limit: nil)` → the Query hash, or `{ error: :invalid_query, detail: }`, or `{ error: :query_failed, detail: }`.
- Registry symbol: `:analyze` → `Tools::Analyze` in `ToolRegistry::TOOL_CLASSES`, so `ToolRegistry.read_tools` includes it.

- [ ] **Step 1: Write the failing test**

```ruby
# spec/domains/assistant/tools/analyze_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::Analyze do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    it "returns an aggregate result for a valid query" do
      create(:commerce_order)
      result = described_class.new.execute(model: "orders", metric: "count")
      expect(result[:groups]).to eq([{ key: "all", value: 1 }])
    end

    it "passes invalid_query through to the caller" do
      result = described_class.new.execute(model: "accounts")
      expect(result[:error]).to eq(:invalid_query)
      expect(result[:detail]).to be_present
    end

    it "wraps an unexpected runtime failure as query_failed" do
      allow(Assistant::Analytics::Query).to receive(:call).and_raise(StandardError, "boom")
      result = described_class.new.execute(model: "orders", metric: "count")
      expect(result[:error]).to eq(:query_failed)
    end

    it "is exposed via ToolRegistry.read_tools" do
      expect(Assistant::ToolRegistry.read_tools).to include(described_class)
    end
  end
end
```

- [ ] **Step 2: Run test to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/analyze_spec.rb`
Expected: FAIL — `uninitialized constant Assistant::Tools::Analyze`.

- [ ] **Step 3: Write the tool**

```ruby
# app/domains/assistant/services/tools/analyze.rb
# frozen_string_literal: true

module Assistant
  module Tools
    # Read-only analytics query builder. The model supplies a structured spec;
    # Analytics::Spec validates it against the whitelist and Analytics::Query
    # executes it. Never writes. See Assistant::Analytics::Registry for the
    # queryable models and their allowed metrics/groups/filters.
    class Analyze < Base
      description <<~DESC
        Read-only analytics over: orders, invoices, cashiers, sessions, customers,
        providers, services, products. Supply a structured query.
        - model: one of the names above (required).
        - mode: "aggregate" (default) for counts/sums/buckets, or "records" for a capped list.
        - metric: "count" (default), or "<alias>" e.g. orders:"revenue"/"avg_total", invoices:"total", sessions:"avg_duration".
        - group_by: a dimension, e.g. orders:"status"/"day"/"hour"/"attendant"/"service"/"product".
        - filters: JSON array, e.g. '[{"col":"status","op":"eq","value":"completed"}]'.
        - date_range: a preset ("today","yesterday","this_week","last_week","this_month","last_month","last_7_days","last_30_days") or '{"from":"YYYY-MM-DD","to":"YYYY-MM-DD"}'. Not supported for providers/services/products.
        - order: "value desc" | "value asc". limit: capped server-side.
        On a bad spec it returns {error:"invalid_query", detail}. Never invent numbers — only report what this returns.
      DESC

      param :model,      type: :string,  required: true,  desc: "orders|invoices|cashiers|sessions|customers|providers|services|products"
      param :mode,       type: :string,  required: false, desc: 'aggregate (default) or records'
      param :metric,     type: :string,  required: false, desc: 'aggregate alias; default count'
      param :group_by,   type: :string,  required: false, desc: 'dimension to group by'
      param :filters,    type: :string,  required: false, desc: 'JSON array of {col,op,value}'
      param :date_range, type: :string,  required: false, desc: 'preset name or {from,to} JSON'
      param :order,      type: :string,  required: false, desc: '"value desc" or "value asc"'
      param :limit,      type: :integer, required: false, desc: 'row/group cap'

      def self.read?  = true
      def self.write? = false

      def execute(model:, mode: "aggregate", metric: nil, group_by: nil, filters: nil, date_range: nil, order: nil, limit: nil)
        result = Analytics::Spec.call(
          model: model, mode: mode, metric: metric, group_by: group_by,
          filters: filters, date_range: date_range, order: order, limit: limit
        )
        return { error: :invalid_query, detail: result.error[:detail] } if result.error

        Analytics::Query.call(result.query)
      rescue StandardError => e
        Rails.logger.warn("[Assistant::Tools::Analyze] #{e.class}: #{e.message}")
        { error: :query_failed, detail: e.message }
      end
    end
  end
end
```

- [ ] **Step 4: Register in ToolRegistry**

In `app/domains/assistant/services/tool_registry.rb`, add to the `TOOL_CLASSES` hash (after `mark_provider_unavailable:`):

```ruby
      mark_provider_unavailable: Tools::MarkProviderUnavailable,
      analyze: Tools::Analyze
```

- [ ] **Step 5: Run tests**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/analyze_spec.rb spec/domains/assistant/tool_registry_spec.rb`
Expected: PASS. If `tool_registry_spec.rb` asserts an exact tool count/list, update it to include `:analyze` / `Tools::Analyze`.

- [ ] **Step 6: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/tools/analyze.rb app/domains/assistant/services/tool_registry.rb
git add app/domains/assistant/services/tools/analyze.rb app/domains/assistant/services/tool_registry.rb spec/domains/assistant/tools/analyze_spec.rb spec/domains/assistant/tool_registry_spec.rb
git commit -m "✨ Add analyze tool and register it in ToolRegistry"
```

---

## Task 6: Rename classifier category :report → :analytics

**Files:**
- Modify: `app/domains/assistant/services/category_classifier.rb`
- Modify: `app/domains/assistant/services/centroid_classifier.rb`
- Modify: `app/domains/assistant/services/category_centroids.rb`
- Test (modify): `spec/domains/assistant/category_classifier_spec.rb`

**Interfaces:**
- Produces: `CategoryClassifier::CATEGORIES` contains `:analytics` (not `:report`); `CentroidClassifier::INTENT_CATEGORIES` contains `:analytics`; `CategoryCentroids::EXAMPLES` has an `:analytics` key.

- [ ] **Step 1: Update the classifier spec first (failing)**

In `spec/domains/assistant/category_classifier_spec.rb`:
- In the `CATEGORIES` example, replace `:report` with `:analytics`.
- In the centroid-first `{...}` map, change `"how's today going" => :report` to `"how's today going" => :analytics`.
- In the LLM-fallback `cases` map, replace the five `=> :report` entries with `=> :analytics` and add analytics utterances:

```ruby
      "report" => :analytics,
      "status update" => :analytics,
      "how's today going" => :analytics,
      "revenue this week" => :analytics,
      "top services by revenue" => :analytics,
      "summary" => :analytics,
```

- [ ] **Step 2: Run to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/category_classifier_spec.rb:6`
Expected: FAIL — `CATEGORIES` still contains `:report`.

- [ ] **Step 3: Rename in `category_classifier.rb`**

- In `CATEGORIES`, change `:report` to `:analytics`.
- In `SYSTEM_PROMPT`, replace the `- report:` block with:

```
      - analytics:     Operational status, summaries, stats, and any data
                       question over a time range, ranking/breakdown, or specific
                       records. Read-only — never writes.
                       Examples: "report", "how's today going", "summary",
                                 "revenue this week", "top services by revenue",
                                 "busiest provider last month",
                                 "list Alice's sessions", "show unpaid invoices"
```

Also update the `- multi:` description line that reads `customer_ops, session_ops, lookup, or report` to `... lookup, or analytics`.

- [ ] **Step 4: Rename in `centroid_classifier.rb`**

Change `INTENT_CATEGORIES` from `... :report :lookup ...` to `... :analytics :lookup ...`.

- [ ] **Step 5: Rename in `category_centroids.rb`**

Rename the `report:` key in `EXAMPLES` to `analytics:` and extend its examples:

```ruby
      analytics: [
        "report",
        "daily report",
        "status update",
        "how's today going",
        "give me today's stats",
        "summary",
        "today's overview",
        "dashboard",
        "what happened today",
        "how many customers today",
        "revenue this week",
        "revenue last month",
        "top services by revenue",
        "busiest provider this week",
        "orders by status",
        "list Alice's sessions",
        "show unpaid invoices"
      ].freeze,
```

- [ ] **Step 6: Run tests**

Run: `with-rvm bundle exec rspec spec/domains/assistant/category_classifier_spec.rb spec/domains/assistant/centroid_classifier_spec.rb`
Expected: PASS for non-VCR examples. For `:mistral`/`vcr` examples whose cassettes don't exist yet, record them:
`RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/category_classifier_spec.rb` (requires a live Mistral key; if unavailable, mark the new cases `pending` with a note, matching the existing pending pattern in `desk_agent_spec.rb`).

- [ ] **Step 7: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/category_classifier.rb app/domains/assistant/services/centroid_classifier.rb app/domains/assistant/services/category_centroids.rb
git add app/domains/assistant/services/category_classifier.rb app/domains/assistant/services/centroid_classifier.rb app/domains/assistant/services/category_centroids.rb spec/domains/assistant/category_classifier_spec.rb
git commit -m "✨ Rename classifier category report → analytics"
```

---

## Task 7: Orchestrator routes :analytics to DeskAgent

**Files:**
- Modify: `app/domains/assistant/services/orchestrator.rb:83`
- Test: reuse existing orchestrator specs (verify path).

**Interfaces:**
- Consumes: `CategoryClassifier` now emits `:analytics`.
- Produces: `Orchestrator#run_pipeline` routes `%i[meta lookup analytics]` to `run_desk`.

- [ ] **Step 1: Find the orchestrator spec that asserts report routing**

Run: `with-rvm bundle exec rspec --dry-run spec/domains/assistant 2>/dev/null; grep -rn "report" spec/domains/assistant/orchestrator_spec.rb 2>/dev/null`
Expected: locate any example referencing `:report` routing.

- [ ] **Step 2: Write/adjust a failing routing test**

If `spec/domains/assistant/orchestrator_spec.rb` exists and references `:report` → `run_desk`, change it to `:analytics`. If no such example exists, add one:

```ruby
  it "routes an :analytics message to the DeskAgent read lane" do
    allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)
    desk = instance_double(Assistant::DeskAgent, ask: double(content: "Revenue today: ₱0.00"))
    allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk)

    described_class.new(chat: create(:assistant_chat)).call(message: "revenue this week")

    expect(desk).to have_received(:ask).with("revenue this week")
  end
```

- [ ] **Step 3: Run to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/orchestrator_spec.rb -e analytics`
Expected: FAIL — `:analytics` not in the desk lane list.

- [ ] **Step 4: Update the lane list**

In `orchestrator.rb`, line 83, change:

```ruby
      return run_desk(message: message) if %i[meta lookup report].include?(category)
```

to:

```ruby
      return run_desk(message: message) if %i[meta lookup analytics].include?(category)
```

- [ ] **Step 5: Run tests**

Run: `with-rvm bundle exec rspec spec/domains/assistant/orchestrator_spec.rb`
Expected: PASS.

- [ ] **Step 6: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/orchestrator.rb
git add app/domains/assistant/services/orchestrator.rb spec/domains/assistant/orchestrator_spec.rb
git commit -m "✨ Route analytics category to DeskAgent read lane"
```

---

## Task 8: DeskAgent analytics instructions + unit tests

**Files:**
- Modify: `app/domains/assistant/services/desk_agent.rb` (instructions)
- Test (modify): `spec/domains/assistant/desk_agent_spec.rb`

**Interfaces:**
- Consumes: `Tools::Analyze` (already in `read_tools`).
- Produces: DeskAgent prompt documents the `analyze` tool under an **Analytics** section; the four fixed report tools remain for the canonical daily report.

- [ ] **Step 1: Write failing prompt-content tests (append to `desk_agent_spec.rb`)**

```ruby
  describe "analytics instructions" do
    subject(:prompt) { described_class.instructions.call }

    it "documents the analyze tool" do
      expect(prompt).to match(/analyze/)
      expect(prompt).to match(/analytics/i)
    end

    it "keeps the canonical daily report on the fixed tools" do
      expect(prompt).to include("orders_summary_today")
    end

    it "tells the model never to compute or invent numbers" do
      expect(prompt).to match(/never (compute|invent)/i)
    end
  end

  it "exposes the analyze tool in its tool set" do
    expect(described_class.tools.call).to include(Assistant::Tools::Analyze)
  end
```

- [ ] **Step 2: Run to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/desk_agent_spec.rb -e "analyze"`
Expected: FAIL — prompt lacks "analyze".

- [ ] **Step 3: Update DeskAgent instructions**

In `desk_agent.rb`, rename the `## Reports (live data)` heading to `## Analytics (live data)` and, immediately after the existing SCOPED-question paragraph (before `# Knowledge`), insert:

```
        ### Open analytics & investigation (the `analyze` tool)
        For anything beyond today's canonical report — a different time range, a
        ranking/breakdown, or a list of specific records — call the `analyze`
        tool. You supply a structured query (model + metric + group_by + filters
        + date_range); it computes the numbers. The canonical "how's today going"
        report still uses the four fixed tools above; use `analyze` for everything
        else.
        - Aggregates: "revenue this week" →
          analyze(model:"orders", metric:"revenue", date_range:"this_week").
        - Rankings: "top services by revenue" →
          analyze(model:"orders", metric:"revenue", group_by:"service", order:"value desc").
        - Records: "list Alice's sessions" → first find her code with a lookup
          tool, then analyze(model:"sessions", mode:"records",
          filters:[{col:"customer_id",op:"eq",value:<id>}]).
        Render aggregate groups as a markdown table (dimension | value) and record
        lists as a table of the returned fields. Express durations human-readably.
        Never compute or invent a number — report only what `analyze` returns. If
        it returns {error:"invalid_query"}, refine the query or say you can't break
        it down that way. For a specific person's contact details, use the find
        lookup tools, not `analyze` (it never returns raw phone/email).
```

- [ ] **Step 4: Run tests**

Run: `with-rvm bundle exec rspec spec/domains/assistant/desk_agent_spec.rb`
Expected: PASS for non-VCR examples (existing VCR examples unchanged).

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/desk_agent.rb
git add app/domains/assistant/services/desk_agent.rb spec/domains/assistant/desk_agent_spec.rb
git commit -m "✨ Document analyze tool in DeskAgent analytics instructions"
```

---

## Task 9: DeskAgent analytics integration specs (VCR)

**Files:**
- Test (modify): `spec/domains/assistant/desk_agent_spec.rb`

**Interfaces:**
- Consumes: the full stack (DeskAgent + `analyze`).
- Produces: end-to-end examples proving the analytics lane composes `analyze` and narrates tool output. These require recorded DeepSeek cassettes; if no live key is available, follow the existing `pending(...)` pattern so the suite stays green.

- [ ] **Step 1: Add integration examples**

```ruby
  it "answers a ranged revenue question via analyze",
    vcr: {
      cassette_name: "assistant/desk_agent/analytics_revenue_this_week",
      match_requests_on: %i[method uri]
    } do
    create(:commerce_order, :completed).update_columns(total_cents: 250_00)
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("what's our revenue this week?")

    expect(reply.content).to match(/revenue/i)
  end

  it "ranks top services by revenue via analyze",
    vcr: {
      cassette_name: "assistant/desk_agent/analytics_top_services",
      match_requests_on: %i[method uri]
    } do
    service = create(:catalog_service, name: "Haircut")
    order   = create(:commerce_order, :completed)
    order.line_items.create!(kind: :service, description: "Haircut", catalog_item: service,
                             amount_type: :fixed, unit_price: Money.new(200_00), unit_qty: 1)
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("top services by revenue this month")

    expect(reply.content).to match(/haircut/i)
  end
```

- [ ] **Step 2: Record cassettes (if a live DeepSeek key is configured)**

Run: `RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/desk_agent_spec.rb -e analyze`
Expected: cassettes written under `spec/cassettes/assistant/desk_agent/`. If no live key is available, change each new example to `pending("needs cassette recording with live DeepSeek key")` (matching the existing pending example at `desk_agent_spec.rb:75`) and skip recording.

- [ ] **Step 3: Run the suite**

Run: `with-rvm bundle exec rspec spec/domains/assistant/desk_agent_spec.rb`
Expected: PASS (recorded) or PENDING (no key) — never failing.

- [ ] **Step 4: Commit**

```bash
git add spec/domains/assistant/desk_agent_spec.rb spec/cassettes/assistant/desk_agent/
git commit -m "✅ Add DeskAgent analytics integration specs"
```

---

## Task 10: Full suite + docs

**Files:**
- Modify: `app/domains/assistant/ARCHITECTURE.md` (document the analytics lane)

- [ ] **Step 1: Run the assistant suite**

Run: `with-rvm bundle exec rspec spec/domains/assistant`
Expected: green (pending allowed for unrecorded cassettes).

- [ ] **Step 2: Update ARCHITECTURE.md**

In `app/domains/assistant/ARCHITECTURE.md`, update the read-lane / DeskAgent section: note the `:report` → `:analytics` rename and add a short paragraph describing the `analyze` tool and its three units (`Analytics::Registry`, `Analytics::Spec`, `Analytics::Query`), the whitelist/indexed-filter/no-bulk-PII guarantees, and that DeepSeek v4 Pro drives the lane. Mention the 8 queryable models and that line-item grouping (service/product revenue) is the only cross-table path.

- [ ] **Step 3: Commit**

```bash
git add app/domains/assistant/ARCHITECTURE.md
git commit -m "📝 Document analytics query builder in assistant ARCHITECTURE"
```

---

## Self-Review

**Spec coverage:**
- Single safe query-builder tool → Task 5. ✔
- One tool, `mode: :aggregate|:records` → Task 5 params; Task 3 modes. ✔
- Whitelisted join paths (belongs_to + line_item) → Tasks 1, 3, 4. ✔
- Whitelisted + indexed filters (asserted) → Task 1 index guard; Task 2 validation. ✔
- Whitelisted aggregates/groups → Task 1 data; Task 2 validation. ✔
- Whitelisted record projection, ~25 cap, no bulk PII → Task 1 projections; Task 3 records + PII test. ✔
- `:report` → `:analytics` outright (classifier, centroids, orchestrator) → Tasks 6, 7. ✔
- 8 named models only → Task 1. ✔
- Keep 4 fixed report tools for canonical report → Task 8 instructions + test. ✔
- DeepSeek v4 Pro unchanged → no model change anywhere. ✔
- Multi-tenant isolation → relies on Apartment (models are tenant-scoped); no `unscoped`/`switch` used. ✔
- Error handling: `invalid_query` (Task 2/5), `query_failed` (Task 5), runtime caught by `run_desk` (existing). ✔
- Testing: unit (1–5), classifier (6), routing (7), prompt (8), integration (9), suite/docs (10). ✔

**Placeholder scan:** No "TBD"/"similar to"/"add error handling" — every step shows code or exact edits. The only deferrals are VCR cassette recordings gated on a live key, with an explicit `pending` fallback (matches the existing repo pattern).

**Type consistency:** `Spec.call` → `Result(query, error)`; `Result.error` is `{ code:, detail: }`; `Tools::Analyze` maps it to `{ error:, detail: }` for the LLM. `Query.call(spec)` consumes `Spec::Query`. GroupDef `:type` values (`:column/:time/:belongs_to/:line_item`) match between Registry (Task 1), Query dispatch (Task 3), and line-item impl (Task 4). `metric_alias`, `group_def`, `date_range`, `limit` names consistent across Tasks 2–4.

**Open risk flagged to the user:** `sessions`/`orders` polymorphic FK filters (`owner_id`, `customer_id`) are filtered by id without pinning `*_type`. Acceptable for v1 given tenant scoping (providers own events; customers are the customer assoc), but noted as a known limitation. Cross-table grouping is intentionally limited to Order line items (service/product) — no other line-item paths in v1.
