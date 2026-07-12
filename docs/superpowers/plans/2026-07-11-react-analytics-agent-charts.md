# ReAct AnalyticsAgent Chart Output Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `ReAct::AnalyticsAgent` produce chart-ready data (bar/line, including
date-range comparisons) that `ReAct::ChatJob` attaches to its broadcast reply as
`content.charts`, in the exact shape `AnalyticsChart.jsx` already renders for
`Assistant::DeskAgent` — with zero frontend changes.

**Architecture:** Port `Assistant::ChartDeriver`/`ChartBuilder`'s "recompute the real
numbers server-side from tool-call arguments, never trust the LLM's own result" pattern
onto ReAct's own `analyze` engine (`ReAct::Tools::Analyze::{Registry,Spec,Runner}`).
`AnalyticsAgent` gains an `output_schema` (`message` + optional `chart_hint`).
`ReAct::ChatJob` finds the analytics sub-chat(s) delegated to this turn (via
`spawning_tool_call_id`, the same lookup `AgentTool#find_or_spawn` already uses), reads
their `analyze` tool-call arguments and `chart_hint` off the chat's own trajectory
(`Container[:projection]`), and merges the resulting chart(s) into the broadcast reply.

**Tech Stack:** Ruby on Rails, RSpec, `dry-struct`/`dry-types` (matching this codebase's
existing `Domain::Steps::*` value-object pattern), `ruby_llm-schema`, VCR for live-model
smoke tests.

## Global Constraints

- Full design doc: `docs/superpowers/specs/2026-07-11-react-analytics-agent-charts-design.md`
  (read before starting — every task below implements a numbered section of it).
- **Naming correction vs. the design doc's early drafts:** classes are flat
  `ReAct::ChartTypes`/`ChartSeriesSpec`/`ChartDirective`/`ChartDeriver`/`ChartBuilder` —
  **not** `ReAct::Charts::*`. `config/application.rb` pushes every immediate subdirectory
  of `app/domains/re_act/` as its own Zeitwerk autoload root mapped directly to `ReAct`
  (verified: this is why `models/chat.rb` → `ReAct::Chat`, not `ReAct::Models::Chat`), so
  a new `charts/` subdirectory follows the same flat-namespace rule. The design doc
  (current version) already reflects this — if you see `Charts::` anywhere, the doc is
  stale; trust this plan.
- Ruby version manager: run every Ruby/Rails/RSpec command through `with-rvm` (see
  session RVM guidance) — e.g. `with-rvm bin/rspec spec/path/to_spec.rb`.
- Run `with-rvm bin/rubocop <changed files>` after each task and fix offenses before
  committing (project convention, `CLAUDE.md`).
- Never invent or trust a number from the model — every chart figure must be
  server-recomputed from `analyze` tool-call *arguments*, never the tool's own *result*
  (design doc §1, §2).
- Every step that changes code must leave the affected spec file green before moving on.
- Commit after each task (not after each step) unless a step's own instructions say
  otherwise — this repo's convention is "make the change, run tests, report; the user
  commits" per `CLAUDE.md`'s git-operations rule, so **steps below stage files with
  `git add` but do not run `git commit`** unless you've been explicitly told you may
  commit freely this session.

---

### Task 1: `Runner` — expose raw numeric magnitude

**Files:**
- Modify: `app/domains/re_act/agents/tools/analyze/runner.rb:129-150` (`finalize`)
- Test: `spec/domains/re_act/agents/tools/analyze/runner_spec.rb`

**Interfaces:**
- Consumes: nothing new — `Runner.call(validated)` keeps its existing signature.
- Produces: `Runner.call(validated)` now returns a hash with an added `raw_values:` key —
  `Array<[String, Float]>`, same order and same `.first(limit)` slice as the existing
  `groups:` key, holding the numeric value for each group — for a money metric, already
  converted to MAJOR currency units (matching what `.format` displays), not raw cents;
  for any other metric, the plain aggregate value. Task 3 (`ChartBuilder`) zips `groups`
  with `raw_values` by index with no further currency handling of its own.
  **[Amended during implementation]** — the first draft of this task left `raw_values` as
  unscaled raw cents for money metrics; Task 3's implementer worked around it with a
  hardcoded `/100.0` in `ChartBuilder`, which the controller caught in review (wrong
  layer — duplicates `Runner`'s own `money`/`curr` locals — and incorrect for any
  currency without exactly 100 subunits per major unit) and fixed here instead, using
  the `money` gem's own `Money#to_f` (the same currency-aware conversion `.format`
  already uses). The code and test below reflect the corrected, as-built version.

- [ ] **Step 1: Write the failing tests**

Add these two examples to `spec/domains/re_act/agents/tools/analyze/runner_spec.rb`,
right after the existing `"formats money metrics with the tenant currency"` example
(around line 83):

```ruby
  it "exposes the raw numeric magnitude for a money metric in major currency units, not raw cents" do
    create(:commerce_order, :completed).update_columns(total_cents: 150_000)

    result = run("orders", metric: "revenue")

    expect(result[:raw_values]).to eq([["all", 1_500.0]]) # 150_000 cents / 100 (PHP subunit_to_unit)
    expect(result[:groups]).to eq([["all", Money.new(150_000, "PHP").format]])
  end

  it "exposes raw_values for a non-money grouped metric, in the same order as groups" do
    create(:commerce_order, :completed)
    create_list(:commerce_order, 2, status: :draft)

    result = run("orders", group_by: "status", order: "value desc")

    expect(result[:raw_values]).to eq([["draft", 2.0], ["completed", 1.0]])
    expect(result[:groups].map(&:first)).to eq(result[:raw_values].map(&:first))
  end
```

- [ ] **Step 2: Run the new tests and verify they fail**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze/runner_spec.rb -e "raw"`
Expected: 2 examples, both FAIL with `key not found: :raw_values` (or `nil` where an array
is expected) — `Runner.finalize` doesn't emit the key yet.

- [ ] **Step 3: Implement the minimal change**

In `app/domains/re_act/agents/tools/analyze/runner.rb`, replace the `finalize` method body:

```ruby
        # Sort on raw values BEFORE money formatting, then cap and format.
        def finalize(groups, validated)
          ordered = case validated.order
                    when :value_desc then groups.sort_by { |_, v| -v.to_f }
                    when :value_asc then groups.sort_by { |_, v| v.to_f }
                    when :key then groups.sort_by { |k, _| k.to_s }
                    else groups
                    end

          money      = validated.entry[:money].include?(validated.metric)
          curr       = currency
          limited    = ordered.first(validated.limit)
          rows       = limited.map { |key, value| [key.to_s, money ? Money.new(value.to_i, curr).format : value] }
          # Same currency-aware conversion .format uses (Money#to_f divides by
          # the currency's actual subunit_to_unit, not a hardcoded 100) — a
          # chart's numeric magnitude for a money metric must be in major
          # units to match its own formatted display value, not raw cents.
          raw_values = limited.map { |key, value| [key.to_s, money ? Money.new(value.to_i, curr).to_f : value.to_f] }

          {
            metric: validated.metric,
            group_key: validated.group_key,
            groups: rows,
            raw_values: raw_values,
            truncated: ordered.size > validated.limit,
            recorded_at: Time.current.iso8601
          }
        end
        private_class_method :finalize
```

This only changes `finalize`'s body — `column_group`/`time_group`/`belongs_to_group`/etc.
above it are untouched. `groups:` (and therefore `Tools::Analyze#render_csv`, i.e. what the
model sees) is byte-for-byte the same as before; `raw_values:` is a new, purely additive key.

- [ ] **Step 4: Run the full runner spec and verify everything passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/tools/analyze/runner_spec.rb`
Expected: all examples PASS (the 2 new ones plus all 11 pre-existing ones, unaffected).

- [ ] **Step 5: Rubocop and stage**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/tools/analyze/runner.rb spec/domains/re_act/agents/tools/analyze/runner_spec.rb
git add app/domains/re_act/agents/tools/analyze/runner.rb spec/domains/re_act/agents/tools/analyze/runner_spec.rb
```

---

### Task 2: Chart value objects + `ChartDeriver`

**Files:**
- Create: `app/domains/re_act/charts/chart_types.rb`
- Create: `app/domains/re_act/charts/chart_series_spec.rb`
- Create: `app/domains/re_act/charts/chart_directive.rb`
- Create: `app/domains/re_act/charts/chart_deriver.rb`
- Test: `spec/domains/re_act/charts/chart_deriver_spec.rb`

**Interfaces:**
- Consumes: nothing (pure Ruby value objects + argument-hash processing).
- Produces:
  - `ReAct::ChartSeriesSpec` — `Dry::Struct` with `label:` (String, required),
    `model:`/`metric:`/`filters:`/`date_range:` (String or nil), `group_by:` (String,
    required).
  - `ReAct::ChartDirective` — `Dry::Struct` with `type:` (String, `"bar"`/`"line"`),
    `title:` (String), `series:` (`Array<ChartSeriesSpec>`).
  - `ReAct::ChartDeriver.call(tool_calls:, hint: nil) → Array<ChartDirective>` — Task 3
    (`ChartBuilder`) and Task 5 (`ChatJob`) consume this.

- [ ] **Step 1: Write the failing test file**

Create `spec/domains/re_act/charts/chart_deriver_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::ChartDeriver do
  describe ".call" do
    it "derives a categorical bar chart from a grouped analyze call" do
      directives = described_class.call(
        tool_calls: [{"model" => "orders", "metric" => "revenue", "group_by" => "provider"}]
      )

      expect(directives.size).to eq(1)
      directive = directives.first
      expect(directive).to be_a(ReAct::ChartDirective)
      expect(directive.type).to eq("bar")
      expect(directive.title).to eq("Revenue by Provider")
      expect(directive.series.size).to eq(1)
      expect(directive.series.first).to be_a(ReAct::ChartSeriesSpec)
      expect(directive.series.first.model).to eq("orders")
      expect(directive.series.first.group_by).to eq("provider")
    end

    it "infers a line chart for a time-series group_by" do
      directives = described_class.call(
        tool_calls: [{"model" => "orders", "metric" => "revenue", "group_by" => "day"}]
      )
      expect(directives.first.type).to eq("line")
    end

    it "merges two date ranges of the same query into one comparison chart" do
      directives = described_class.call(
        tool_calls: [
          {"model" => "orders", "metric" => "revenue", "group_by" => "day", "date_range" => "this_week"},
          {"model" => "orders", "metric" => "revenue", "group_by" => "day", "date_range" => "last_week"}
        ]
      )

      expect(directives.size).to eq(1)
      expect(directives.first.series.map(&:label)).to eq(["This week", "Last week"])
    end

    it "labels an explicit {from,to} range with formatted dates" do
      directives = described_class.call(
        tool_calls: [
          {"model" => "orders", "metric" => "revenue", "group_by" => "provider",
           "date_range" => '{"from":"2026-06-08","to":"2026-06-21"}'},
          {"model" => "orders", "metric" => "revenue", "group_by" => "provider", "date_range" => "today"}
        ]
      )
      expect(directives.first.series.map(&:label)).to include("Jun 8 – Jun 21")
    end

    it "keeps unrelated grouped queries as separate charts" do
      directives = described_class.call(
        tool_calls: [
          {"model" => "orders", "metric" => "revenue", "group_by" => "provider"},
          {"model" => "orders", "metric" => "count", "group_by" => "status"}
        ]
      )
      expect(directives.size).to eq(2)
    end

    it "excludes calls without a group_by (scalar answers)" do
      directives = described_class.call(tool_calls: [{"model" => "orders", "metric" => "count"}])
      expect(directives).to eq([])
    end

    it "returns an empty array when no analyze calls ran" do
      expect(described_class.call(tool_calls: [])).to eq([])
      expect(described_class.call(tool_calls: nil)).to eq([])
    end

    it "skips a malformed call (group_by not string-coercible) without raising, keeping the rest of the turn's charts" do
      directives = described_class.call(
        tool_calls: [
          {"model" => "orders", "metric" => "revenue", "group_by" => ["oops"]}, # malformed — must not raise
          {"model" => "orders", "metric" => "revenue", "group_by" => "provider"}
        ]
      )
      expect(directives.size).to eq(1)
      expect(directives.first.series.first.group_by).to eq("provider")
    end

    context "with a chart_hint" do
      it "lets the hint type override the inferred type" do
        directives = described_class.call(
          tool_calls: [{"model" => "orders", "metric" => "revenue", "group_by" => "day"}],
          hint: {"type" => "bar"}
        )
        expect(directives.first.type).to eq("bar") # inferred would be "line"
      end

      it "falls back to the inferred type for an absent or invalid hint" do
        call = {"model" => "orders", "metric" => "revenue", "group_by" => "day"}
        expect(described_class.call(tool_calls: [call], hint: nil).first.type).to eq("line")
        expect(described_class.call(tool_calls: [call], hint: {"type" => "pie"}).first.type).to eq("line")
      end
    end
  end
end
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/charts/chart_deriver_spec.rb`
Expected: FAIL with `uninitialized constant ReAct::ChartDeriver` (none of the new files exist yet).

- [ ] **Step 3: Create the value objects**

Create `app/domains/re_act/charts/chart_types.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # Local Dry::Types include for the chart value objects (ChartSeriesSpec,
  # ChartDirective) — deliberately NOT ReAct::Domain::Types. Domain:: is the
  # engine-agnostic layer (the framework "knows nothing about care_connect's
  # domain models"); chart rendering is care_connect-specific (money
  # formatting, business models), so it gets its own Types module.
  module ChartTypes
    include Dry.Types()
  end
end
```

Create `app/domains/re_act/charts/chart_series_spec.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # One analyze() call's shape, as chart input — never its numbers. label is
  # the series' display name (a metric name or a date_range's humanized
  # label); everything else passes straight through to
  # Tools::Analyze::Spec.call when ChartBuilder recomputes the real numbers.
  # model/metric/filters/date_range stay optional+nilable (not Strict) so a
  # malformed LLM tool call degrades to a droppable series (ChartDeriver
  # rescues construction), never a raised error for the whole turn.
  class ChartSeriesSpec < Dry::Struct
    attribute :label, ChartTypes::Strict::String
    attribute :model, ChartTypes::String.optional.default(nil)
    attribute :metric, ChartTypes::String.optional.default(nil)
    attribute :group_by, ChartTypes::Strict::String
    attribute :filters, ChartTypes::String.optional.default(nil)
    attribute :date_range, ChartTypes::String.optional.default(nil)
  end
end
```

Create `app/domains/re_act/charts/chart_directive.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # One chart's worth of series, before the numbers are recomputed —
  # ChartDeriver's output, ChartBuilder's input.
  class ChartDirective < Dry::Struct
    attribute :type, ChartTypes::Strict::String # "bar" | "line"
    attribute :title, ChartTypes::Strict::String
    attribute :series, ChartTypes::Array.of(ChartSeriesSpec)
  end
end
```

- [ ] **Step 4: Implement `ChartDeriver`**

Create `app/domains/re_act/charts/chart_deriver.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # Turns the `analyze` tool CALLS that ran during an AnalyticsAgent delegation
  # into ChartBuilder directives. Tool-call ARGUMENTS (not results) are the
  # reliable signal that chartable analysis happened. Any call with a
  # group_by becomes a chart; two calls that differ only in date_range merge
  # into a single comparison chart. Ports Assistant::ChartDeriver onto
  # ReAct::Tools::Analyze's own argument shape (no `mode` param — that tool is
  # aggregation-only, records listings are ReAct::Tools::Query's job).
  module ChartDeriver
    module_function

    TIME_GROUPS = %w[day hour].freeze

    # tool_calls: an Enumerable of argument hashes (string or symbol keys) —
    #   ChatJob passes ReAct::Domain::Steps::Action#arguments.
    # hint: the AnalyticsAgent's optional {type, emphasis} chart_hint — it
    #   only overrides the inferred chart type; numbers and assembly stay
    #   server-side.
    # Returns an Array of ChartDirective, silently skipping any call whose
    # arguments don't produce a valid ChartSeriesSpec (see #series_spec).
    def call(tool_calls:, hint: nil)
      hint_type = hint_type(hint)
      chartable = Array(tool_calls).map { |tc| normalize(tc) }.select { |a| chartable?(a) }.uniq
      return [] if chartable.empty?

      chartable.group_by { |a| [a["model"], metric(a), a["group_by"]] }
        .filter_map { |_key, calls| directive_for(calls, hint_type) }
    end

    def normalize(tool_call)
      raw = tool_call.respond_to?(:to_h) ? tool_call.to_h : {}
      raw.stringify_keys
    end
    private_class_method :normalize

    def chartable?(args)
      args["group_by"].present?
    end
    private_class_method :chartable?

    def directive_for(calls, hint_type)
      multi  = calls.size > 1
      series = calls.filter_map { |args| series_spec(args, multi:) }
      return nil if series.empty?

      ChartDirective.new(type: hint_type || chart_type(calls.first["group_by"]), title: title_for(calls.first), series:)
    end
    private_class_method :directive_for

    # nil (not raise) on a malformed args hash — one bad call degrades this
    # directive by one series, never kills the whole turn's charts.
    def series_spec(args, multi:)
      ChartSeriesSpec.new(
        label: multi ? range_label(args["date_range"]) : metric_label(metric(args)),
        model: args["model"],
        metric: args["metric"],
        group_by: args["group_by"],
        filters: args["filters"],
        date_range: args["date_range"]
      )
    rescue Dry::Struct::Error, Dry::Types::CoercionError
      nil
    end
    private_class_method :series_spec

    def chart_type(group_by)
      TIME_GROUPS.include?(group_by.to_s) ? "line" : "bar"
    end
    private_class_method :chart_type

    def hint_type(hint)
      type = hint.is_a?(Hash) ? (hint["type"] || hint[:type]).to_s : nil
      %w[bar line].include?(type) ? type : nil
    end
    private_class_method :hint_type

    def title_for(args)
      "#{metric_label(metric(args))} by #{humanize(args["group_by"])}"
    end
    private_class_method :title_for

    def metric(args)
      args["metric"].presence || "count"
    end
    private_class_method :metric

    def metric_label(alias_name)
      humanize(alias_name.to_s.split(":").first)
    end
    private_class_method :metric_label

    def humanize(token)
      token.to_s.tr("_", " ").capitalize
    end
    private_class_method :humanize

    # "this_week" -> "This week"; {from,to} JSON -> "Jun 8 – Jun 21"; blank -> "All time".
    def range_label(date_range)
      return "All time" if date_range.blank?

      preset = date_range.to_s
      return humanize(preset) unless preset.start_with?("{")

      explicit_range_label(preset)
    end
    private_class_method :range_label

    def explicit_range_label(json)
      parsed = JSON.parse(json)
      from   = Date.parse(parsed["from"].to_s).strftime("%b %-d")
      to     = Date.parse(parsed["to"].to_s).strftime("%b %-d")
      from == to ? from : "#{from} – #{to}"
    rescue JSON::ParserError, Date::Error, TypeError
      json
    end
    private_class_method :explicit_range_label
  end
end
```

- [ ] **Step 5: Run the test and verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/charts/chart_deriver_spec.rb`
Expected: all 11 examples PASS.

- [ ] **Step 6: Rubocop and stage**

```bash
with-rvm bin/rubocop app/domains/re_act/charts/ spec/domains/re_act/charts/chart_deriver_spec.rb
git add app/domains/re_act/charts/chart_types.rb app/domains/re_act/charts/chart_series_spec.rb \
  app/domains/re_act/charts/chart_directive.rb app/domains/re_act/charts/chart_deriver.rb \
  spec/domains/re_act/charts/chart_deriver_spec.rb
```

---

### Task 3: `ChartBuilder`

**Files:**
- Create: `app/domains/re_act/charts/chart_builder.rb`
- Test: `spec/domains/re_act/charts/chart_builder_spec.rb`

**Interfaces:**
- Consumes: `ReAct::ChartDirective`/`ReAct::ChartSeriesSpec` (Task 2),
  `ReAct::Tools::Analyze::Registry.fetch(key) → Hash|nil`,
  `ReAct::Tools::Analyze::Spec.call(entry:, metric:, group_by:, filters:, date_range:) → Struct(query:, error:)`,
  `ReAct::Tools::Analyze::Runner.call(validated) → Hash` with `raw_values:` (Task 1).
- Produces: `ReAct::ChartBuilder.call(directives:) → Array<Hash>`, each hash
  `{type:, title:, x_key: "x", series: Array<String>, rows: Array<Hash>}` — the exact
  shape `AnalyticsChart.jsx` renders. Task 5 (`ChatJob`) consumes this.

- [ ] **Step 1: Write the failing test file**

Create `spec/domains/re_act/charts/chart_builder_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::ChartBuilder do
  def directive(type:, series:, title: "Chart")
    ReAct::ChartDirective.new(type:, title:, series: series.map { |s| ReAct::ChartSeriesSpec.new(**s) })
  end

  describe ".call" do
    it "builds a single categorical bar chart with server-computed magnitudes" do
      create(:commerce_order)               # draft
      create(:commerce_order, :completed)

      charts = described_class.call(
        directives: [
          directive(
            type: "bar",
            title: "Orders by status",
            series: [{label: "Orders", model: "orders", metric: "count", group_by: "status"}]
          )
        ]
      )

      expect(charts.size).to eq(1)
      built   = charts.first
      expect(built[:type]).to eq("bar")
      expect(built[:title]).to eq("Orders by status")
      expect(built[:series]).to eq(["Orders"])
      buckets = built[:rows].to_h { |r| [r["x"], r["Orders"]] }
      expect(buckets["draft"]).to eq(1)
      expect(buckets["completed"]).to eq(1)
    end

    it "exposes numeric magnitudes and a formatted display cell for money metrics" do
      create(:commerce_order, :completed).update_columns(total_cents: 250_00)

      charts = described_class.call(
        directives: [
          directive(
            type: "bar",
            title: "Revenue",
            series: [{label: "Revenue", model: "orders", metric: "revenue", group_by: "status"}]
          )
        ]
      )

      row = charts.first[:rows].find { |r| r["x"] == "completed" }
      expect(row["Revenue"]).to eq(250.0)
      expect(row["Revenue__display"]).to eq(Money.new(250_00, Organization.current.currency).format)
    end

    it "aligns two day-bucketed ranges by weekday for a date-range comparison" do
      this_tue = Time.zone.now.beginning_of_week + 1.day + 10.hours
      last_tue = this_tue - 1.week
      create(:commerce_order).update_columns(created_at: this_tue)
      create(:commerce_order).update_columns(created_at: last_tue)

      charts = described_class.call(
        directives: [
          directive(
            type: "line",
            title: "Orders this week vs last",
            series: [
              {label: "This week", model: "orders", metric: "count", group_by: "day", date_range: "this_week"},
              {label: "Last week", model: "orders", metric: "count", group_by: "day", date_range: "last_week"}
            ]
          )
        ]
      )

      built   = charts.first
      expect(built[:series]).to eq(["This week", "Last week"])
      tue_row = built[:rows].find { |r| r["x"] == "Tue" }
      expect(tue_row["This week"]).to eq(1)
      expect(tue_row["Last week"]).to eq(1)
    end

    it "sorts a single day-series chronologically with formatted x labels" do
      create(:commerce_order).update_columns(created_at: Time.zone.parse("2026-06-15 10:00"))
      create(:commerce_order).update_columns(created_at: Time.zone.parse("2026-06-17 10:00"))

      charts = described_class.call(
        directives: [
          directive(
            type: "line",
            title: "Orders by day",
            series: [
              {
                label: "Orders", model: "orders", metric: "count", group_by: "day",
                date_range: '{"from":"2026-06-15","to":"2026-06-21"}'
              }
            ]
          )
        ]
      )

      xs = charts.first[:rows].map { |r| r["x"] }
      expect(xs).to eq(["Jun 15", "Jun 17"])
    end

    it "drops a chart whose series spec references an unknown model without raising" do
      charts = described_class.call(
        directives: [directive(type: "bar", title: "Bad", series: [{label: "Nope", model: "not_a_model", group_by: "status"}])]
      )
      expect(charts).to eq([])
    end

    it "drops a chart with no data rows" do
      charts = described_class.call(
        directives: [
          directive(
            type: "bar",
            title: "Empty",
            series: [{label: "Orders", model: "orders", metric: "count", group_by: "status", date_range: "today"}]
          )
        ]
      )
      expect(charts).to eq([])
    end

    it "returns an empty array when given no directives" do
      expect(described_class.call(directives: nil)).to eq([])
      expect(described_class.call(directives: [])).to eq([])
    end
  end
end
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/charts/chart_builder_spec.rb`
Expected: FAIL with `uninitialized constant ReAct::ChartBuilder`.

- [ ] **Step 3: Implement `ChartBuilder`**

Create `app/domains/re_act/charts/chart_builder.rb`:

```ruby
# frozen_string_literal: true

module ReAct
  # Turns ChartDeriver's directives into render-ready charts. The LLM only
  # supplied the query shape (the same params it passed to the `analyze`
  # tool) per series — never the numbers. Every series is recomputed fresh
  # through Tools::Analyze::Spec + Runner so the figures are server-computed
  # and faithful — mirrors Assistant::ChartBuilder's contract onto ReAct's own
  # analyze engine. Any invalid or empty series drops its chart; this never raises.
  module ChartBuilder
    module_function

    MAX_CHARTS = 2
    MAX_SERIES = 2

    # directives: Array of ReAct::ChartDirective.
    # Returns Array of {type:, title:, x_key:, series: [<labels>], rows: [...]}.
    def call(directives:)
      Array(directives).first(MAX_CHARTS).filter_map { |directive| build(directive) }
    end

    def build(directive)
      raw_series = directive.series.first(MAX_SERIES)
      computed   = raw_series.filter_map { |s| compute_series(s) }
      return nil if computed.empty?

      rows = merge(computed)
      return nil if rows.empty?

      {type: directive.type, title: directive.title, x_key: "x", series: computed.pluck(:label), rows:}
    end
    private_class_method :build

    # Returns {label:, group_by:, range_start:, groups: [{key:, value:, magnitude:}]} or nil.
    def compute_series(series)
      entry = ReAct::Tools::Analyze::Registry.fetch(series.model)
      return nil if entry.nil?

      result = ReAct::Tools::Analyze::Spec.call(
        entry:, metric: series.metric, group_by: series.group_by,
        filters: series.filters, date_range: series.date_range
      )
      return nil if result.error

      finalized = ReAct::Tools::Analyze::Runner.call(result.query)
      groups    = zipped_groups(finalized)
      return nil if groups.blank?

      {label: series.label, group_by: series.group_by, range_start: result.query.date_range&.begin&.to_date, groups:}
    rescue => e
      Rails.logger.warn("[ReAct::ChartBuilder] #{e.class}: #{e.message}")
      nil
    end
    private_class_method :compute_series

    # Runner returns groups (formatted display value) and raw_values (numeric
    # magnitude) as two arrays built from the same ordered/limited list, in
    # the same order — safe to zip by index (not by key, which could collide
    # on a belongs_to/line_item group).
    def zipped_groups(finalized)
      finalized[:groups].zip(finalized[:raw_values]).map do |(key, display), (_key, magnitude)|
        {key:, value: display, magnitude:}
      end
    end
    private_class_method :zipped_groups

    # --- row merging — generic over {key:, value:, magnitude:} groups, ported
    # verbatim from Assistant::ChartBuilder (no Analytics:: coupling there
    # either). ---

    def merge(computed)
      day_comparison?(computed) ? merge_by_day_offset(computed) : merge_by_key(computed)
    end
    private_class_method :merge

    def day_comparison?(computed)
      computed.size > 1 && computed.all? { |s| s[:group_by] == "day" && s[:range_start] }
    end
    private_class_method :day_comparison?

    def merge_by_day_offset(computed)
      reference_start = computed.first[:range_start]
      indexed         = computed.map { |s| [s, offset_map(s)] }
      offsets         = indexed.flat_map { |_s, map| map.keys }.uniq.sort
      offsets.map do |offset|
        row = {"x" => (reference_start + offset).strftime("%a")}
        indexed.each { |s, map| assign_cell(row, s[:label], map[offset]) }
        row
      end
    end
    private_class_method :merge_by_day_offset

    def offset_map(series)
      series[:groups].each_with_object({}) do |group, acc|
        date                                    = parse_date(group[:key])
        acc[(date - series[:range_start]).to_i] = group if date
      end
    end
    private_class_method :offset_map

    def merge_by_key(computed)
      group_by = computed.first[:group_by]
      ordered_keys(computed, group_by).map do |key|
        row = {"x" => x_label(group_by, key)}
        computed.each { |s| assign_cell(row, s[:label], s[:groups].find { |grp| grp[:key] == key }) }
        row
      end
    end
    private_class_method :merge_by_key

    def ordered_keys(computed, group_by)
      keys = computed.flat_map { |s| s[:groups].map { |g| g[:key] } }.uniq
      case group_by
      when "day" then keys.sort_by { |k| parse_date(k) || Date.new(0) }
      when "hour" then keys.sort_by(&:to_i)
      else keys
      end
    end
    private_class_method :ordered_keys

    def x_label(group_by, key)
      case group_by
      when "day" then parse_date(key)&.strftime("%b %-d") || key.to_s
      when "hour" then format("%02d:00", key.to_i)
      else key.to_s
      end
    end
    private_class_method :x_label

    def parse_date(key)
      Date.parse(key.to_s)
    rescue ArgumentError, TypeError
      nil
    end
    private_class_method :parse_date

    def assign_cell(row, label, group)
      row[label]               = group ? group[:magnitude] : 0
      row["#{label}__display"] = group ? group[:value].to_s : nil
    end
    private_class_method :assign_cell
  end
end
```

- [ ] **Step 4: Run the test and verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/charts/chart_builder_spec.rb`
Expected: all 7 examples PASS.

- [ ] **Step 5: Rubocop and stage**

```bash
with-rvm bin/rubocop app/domains/re_act/charts/chart_builder.rb spec/domains/re_act/charts/chart_builder_spec.rb
git add app/domains/re_act/charts/chart_builder.rb spec/domains/re_act/charts/chart_builder_spec.rb
```

---

### Task 4: Agent prompts — `AnalyticsAgent` output_schema + chart guidance, `AssistantAgent` insurance line

**Files:**
- Modify: `app/domains/re_act/agents/analytics_agent.rb`
- Modify: `app/domains/re_act/agents/assistant_agent.rb`
- Test: `spec/domains/re_act/agents/analytics_agent_spec.rb`

**Interfaces:**
- Consumes: nothing new from earlier tasks (this task can run any time after Task 1;
  ordered here because Task 5's live smoke exercises it together with Task 5's wiring).
- Produces: `ReAct::AnalyticsAgent.config.output_schema` returns
  `ReAct::AnalyticsAgent::OutputSchema` — a `RubyLLM::Schema` with `message:` (required)
  and `chart_hint:` (optional `{type:, emphasis:}`). Task 5 reads this schema's parsed
  `chart_hint` off the analytics chat's own final message via
  `Container[:projection].from(chat).final_answer.data["chart_hint"]`.

- [ ] **Step 1: Write the failing test**

Add this example to `spec/domains/re_act/agents/analytics_agent_spec.rb`, inside the
existing `RSpec.describe ReAct::AnalyticsAgent do` block:

```ruby
  it "declares an output_schema with an optional chart_hint field" do
    schema = described_class.config.output_schema
    expect(schema).to eq(ReAct::AnalyticsAgent::OutputSchema)

    # RubyLLM::Schema DSL fields register as CLASS-level state (ruby_llm-schema
    # gem, lib/ruby_llm/schema.rb's `class << self; def properties; def
    # required_properties; end` — verified against the installed gem source, not
    # assumed from naming) — no instantiation needed.
    expect(schema.properties.keys.map(&:to_s)).to include("message", "chart_hint")
    expect(schema.required_properties.map(&:to_s)).to eq(["message"]) # chart_hint stays optional
  end
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/analytics_agent_spec.rb -e "output_schema"`
Expected: FAIL — `config.output_schema` is `nil` (`AnalyticsAgent` doesn't declare one yet).

- [ ] **Step 3: Add the output_schema and chart prompt guidance to `AnalyticsAgent`**

In `app/domains/re_act/agents/analytics_agent.rb`, replace the whole file with:

```ruby
# frozen_string_literal: true

module ReAct
  class AnalyticsAgent < Agents::Base
    class OutputSchema < RubyLLM::Schema
      string :message, description: "User-facing answer"
      object :chart_hint,
        description: "Optional. Refines the chart's appearance for a group_by analyze " \
                     "call — omit when no chart applies.",
        required: false do
        string :type, description: "Preferred chart type: 'line' (trend/time) or 'bar' (categorical)"
        string :emphasis, description: "Intent: 'comparison' | 'trend' | 'breakdown'"
      end
    end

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
      - Aggregates: "revenue this week" → analyze(model:"orders", metric:"revenue", date_range:"this_week",
        filters:'[{"col":"status","op":"eq","value":"completed"}]').
      - Revenue and money totals count completed orders only — always add that completed status
        filter unless the user explicitly asks to include cancelled, refunded, or draft orders.
      - Rankings: "top services by revenue" → analyze(model:"orders", metric:"revenue", group_by:"service",
        order:"value desc", filters:'[{"col":"status","op":"eq","value":"completed"}]').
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

      ## Charts (automatic)
      Any analyze call with a group_by is rendered as a chart automatically — you do not
      emit chart data yourself. Optionally set chart_hint.type ("line" for a trend/time
      series, "bar" for a categorical breakdown) and chart_hint.emphasis
      ("trend"/"comparison"/"breakdown") to refine the chart's appearance; omit chart_hint
      entirely when no chart applies (a bare scalar analyze call, no group_by).

      Comparing two ranges ("revenue this week vs last week", or a follow-up like "compare
      that to last week" after you already answered for one range): make EXACTLY TWO
      analyze calls with the SAME model/metric/group_by, differing ONLY in date_range (use
      group_by:"day" for a multi-day range, "hour" for a single day) — they merge into one
      comparison chart. This applies even when you already know one range's answer from
      earlier in the conversation: reissue that call alongside the new one, in this same
      turn, so both ranges are captured together. Do NOT compare bare totals (no group_by)
      — a per-day comparison is always richer and is what the chart needs.

      ## Rules
      - If a tool returns an error, refine the query or say you can't break it down
        that way — never invent a number to fill the gap.
      - Report only what the tools return. Lead with the answer; keep it concise.
    ROLE

    elicitation ReAct::Elicitation::ZERO_BUDGET

    output_schema OutputSchema

    tool Tools::Analyze.new(models: %w[orders invoices customers sessions])
    tool Tools::Query.new(models: %w[sessions customers orders invoices providers])

    # 6, not 4: each parallel tool call in one turn counts as its own action
    # (Trajectory#action_count counts tool calls, not turns) — a multi-bucket
    # report legitimately spends 4 actions on the buckets themselves before the
    # model ever gets a turn to compose the final synthesized answer.
    policy max_steps: 6
  end
end
```

Notes on this diff versus the original file:
- The old `NOTE (out of scope for now, tracked for later): this agent does not yet
  produce chart data...` block is removed — this task is that follow-up.
- `OutputSchema` is nested inside `AnalyticsAgent` and defined first in the class body
  so `output_schema OutputSchema` (declared later, alongside `elicitation`) resolves the
  constant correctly.

- [ ] **Step 4: Add the trailing-data insurance line to `AssistantAgent`**

In `app/domains/re_act/agents/assistant_agent.rb`, find this existing paragraph (inside
the `role` heredoc, right after the "Give each specialist a complete, self-contained
goal..." paragraph and right before "If a specialist's final answer is a question..."):

```ruby
      Give each specialist a complete, self-contained goal — they only see what you
      tell them, not the staff member's original message. Self-contained means every
      relevant detail the staff member DID give — never one they didn't: when
      composing a goal, do not invent or default a value the staff member left out
      (e.g. an absence reason, a time, a service). Delegate without it — the
      specialist will come back with a question if it's required.

      If a specialist's final answer is a question rather than a result (specialists
```

Replace it with (one new paragraph inserted between the two existing ones):

```ruby
      Give each specialist a complete, self-contained goal — they only see what you
      tell them, not the staff member's original message. Self-contained means every
      relevant detail the staff member DID give — never one they didn't: when
      composing a goal, do not invent or default a value the staff member left out
      (e.g. an absence reason, a time, a service). Delegate without it — the
      specialist will come back with a question if it's required.

      A specialist's answer may carry trailing structured data after its prose
      (internal plumbing, not meant for you). Compose your own summary from the
      prose only — never quote, repeat, or forward that trailing data verbatim.

      If a specialist's final answer is a question rather than a result (specialists
```

- [ ] **Step 5: Run the analytics agent spec and verify it passes**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/analytics_agent_spec.rb`
Expected: all examples PASS, including the new `output_schema` one.

- [ ] **Step 6: Run the full agent config spec suite to catch collateral breakage**

Run: `with-rvm bin/rspec spec/domains/re_act/agents/ spec/domains/re_act/application/prompt_spec.rb`
Expected: all PASS — these two prompt edits must not change either agent's `.config`
shape (tools, policy, elicitation) or break `Prompt`'s schema-note injection.

- [ ] **Step 7: Rubocop and stage**

```bash
with-rvm bin/rubocop app/domains/re_act/agents/analytics_agent.rb app/domains/re_act/agents/assistant_agent.rb spec/domains/re_act/agents/analytics_agent_spec.rb
git add app/domains/re_act/agents/analytics_agent.rb app/domains/re_act/agents/assistant_agent.rb spec/domains/re_act/agents/analytics_agent_spec.rb
```

---

### Task 5: `ChatJob` wiring — attach `content.charts`

**Files:**
- Modify: `app/domains/re_act/jobs/chat_job.rb`
- Test: `spec/domains/re_act/jobs/chat_job_spec.rb`

**Interfaces:**
- Consumes: `ReAct::ChartDeriver.call(tool_calls:, hint:)` (Task 2),
  `ReAct::ChartBuilder.call(directives:)` (Task 3), `ReAct::AnalyticsAgent.agent_name`
  (Task 4), `Container[:projection].from(chat) → Domain::Trajectory` (existing —
  `#steps`, `#final_answer`), `ReAct::ToolCall`/`ReAct::Chat`/`ReAct::Message` (existing
  models).
- Produces: the broadcast `reply.content.charts` array on a completed turn, in the shape
  `AnalyticsChart.jsx` renders. This is the final integration point — nothing downstream
  in this plan consumes it besides the frontend (already built, needs no changes).

- [ ] **Step 1: Write the failing tests**

Add this `describe` block to `spec/domains/re_act/jobs/chat_job_spec.rb`, as a new
top-level block inside `RSpec.describe ReAct::ChatJob do ... end` (sibling to the
existing `describe "confirm-decision normalization" do ... end` block):

```ruby
  describe "chart attachment" do
    def analytics_delegation(root_chat, tool_call_id: "tc-analytics")
      message   = root_chat.messages.create!(role: "assistant", content: "delegating", created_at: 1.minute.ago)
      tool_call = message.tool_calls.create!(tool_call_id:, name: "analytics", arguments: {goal: "revenue by status"})
      ReAct::Chat.create!(
        agent: "analytics", goal: "revenue by status", account: root_chat.account,
        parent: root_chat, depth: 1, status: :active, spawning_tool_call: tool_call
      )
    end

    def record_analyze_call(chat, args)
      message = chat.messages.create!(role: "assistant", content: "", created_at: 30.seconds.ago)
      message.tool_calls.create!(tool_call_id: "tc-analyze-#{message.id}", name: "analyze", arguments: args)
    end

    def record_final_answer(chat, message: "Here's revenue by status.", chart_hint: nil)
      content_raw = {"message" => message}
      content_raw["chart_hint"] = chart_hint if chart_hint
      chat.messages.create!(role: "assistant", content_raw:, created_at: 10.seconds.ago)
    end

    it "attaches a chart derived from the analytics delegation's analyze calls" do
      organization = account.current_tenant
      create(:commerce_order, :completed).update_columns(total_cents: 100_00)
      create(:commerce_order, status: :draft)

      root_chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      analytics = analytics_delegation(root_chat)
      record_analyze_call(analytics, {"model" => "orders", "metric" => "revenue", "group_by" => "status"})
      record_final_answer(analytics)
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Revenue by status is shown."})

      expect { described_class.new.perform(account.id, {"message" => "revenue by status"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(
          a_hash_including(
            "reply" => a_hash_including(
              "content" => a_hash_including(
                "charts" => [a_hash_including("type" => "bar", "title" => "Revenue by Status")]
              )
            )
          )
        )
    end

    it "honors chart_hint from the analytics chat's own final answer" do
      organization = account.current_tenant
      create(:commerce_order, :completed)

      root_chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      analytics = analytics_delegation(root_chat)
      record_analyze_call(analytics, {"model" => "orders", "metric" => "count", "group_by" => "day"})
      record_final_answer(analytics, chart_hint: {"type" => "bar"}) # inferred would be "line"
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Here you go."})

      expect { described_class.new.perform(account.id, {"message" => "orders by day"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(
          a_hash_including(
            "reply" => a_hash_including(
              "content" => a_hash_including("charts" => [a_hash_including("type" => "bar")])
            )
          )
        )
    end

    it "omits the charts key when the turn never delegated to analytics" do
      organization = account.current_tenant
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Queued."})

      expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("reply" => a_hash_including("content" => {})))
    end

    it "delivers the text reply and omits charts when chart derivation raises" do
      organization = account.current_tenant
      root_chat    = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      analytics_delegation(root_chat)
      allow(ReAct::ChartDeriver).to receive(:call).and_raise(StandardError, "boom")
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Queued anyway."})

      expect { described_class.new.perform(account.id, {"message" => "revenue"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("reply" => a_hash_including("text" => "Queued anyway.", "content" => {})))
    end
  end
```

- [ ] **Step 2: Run the new tests and verify they fail**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/chat_job_spec.rb -e "chart attachment"`
Expected: the first two examples FAIL (no `"charts"` key exists in `content` yet, since
`content` is always `{}`); the third and fourth PASS already (current behavior happens to
match — confirm this, don't worry if so).

- [ ] **Step 3: Implement the wiring**

In `app/domains/re_act/jobs/chat_job.rb`, replace `final_reply_for` (currently):

```ruby
    def final_reply_for(chat, envelope)
      message = final_answer_message(chat)
      {
        id: message&.id,
        role: "assistant",
        content: {},
        text: envelope[:message],
        time: ((message&.created_at || Time.zone.now).to_f * 1000).to_i
      }
    end
```

with:

```ruby
    def final_reply_for(chat, envelope)
      message = final_answer_message(chat)
      {
        id: message&.id,
        role: "assistant",
        content: {charts: charts_for(chat)}.compact_blank,
        text: envelope[:message],
        time: ((message&.created_at || Time.zone.now).to_f * 1000).to_i
      }
    end

    # Chart data for the analytics delegation(s) this root turn made, if any —
    # see docs/superpowers/specs/2026-07-11-react-analytics-agent-charts-design.md.
    # Never raises: a chart build failure must never block the text reply.
    def charts_for(chat)
      directives = analytics_chats_this_turn(chat.root).flat_map do |analytics_chat|
        trajectory = Container[:projection].from(analytics_chat)
        calls      = trajectory.steps.select { |s| s.is_a?(Domain::Steps::Action) && s.tool_name == "analyze" }
        hint       = trajectory.final_answer&.data&.dig("chart_hint")
        ChartDeriver.call(tool_calls: calls.map(&:arguments), hint:)
      end
      ChartBuilder.call(directives:)
    rescue => e
      Rails.logger.warn("[ReAct::ChatJob] chart build failure — #{e.class}: #{e.message}")
      []
    end

    # Delegation tool_calls named "analytics", made on the root THIS turn, resolved
    # to their spawned/reused child chat via spawning_tool_call_id — the same
    # lookup AgentTool#find_or_spawn itself uses (infrastructure/tools/agent_tool.rb),
    # so it's correct even across a redelegation within one turn: a reused chat's
    # FK is overwritten to point at the LATEST delegating tool_call, so an earlier
    # tool_call from the same turn resolves to nil here and is dropped.
    def analytics_chats_this_turn(root_chat)
      boundary_id = root_chat.messages.by(:user).untagged.order(:created_at, :id).last&.id || 0
      ToolCall
        .joins(:message)
        .where(name: AnalyticsAgent.agent_name)
        .where(assistant_messages: {assistant_chat_id: root_chat.id, id: boundary_id..})
        .filter_map { |tool_call| Chat.find_by(spawning_tool_call_id: tool_call.id) }
    end
```

Both new methods go in the `private` section, immediately after `final_reply_for`
(before `final_answer_message`).

- [ ] **Step 4: Run the chart-attachment tests and verify they pass**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/chat_job_spec.rb -e "chart attachment"`
Expected: all 4 examples PASS.

- [ ] **Step 5: Run the full ChatJob spec to catch regressions**

Run: `with-rvm bin/rspec spec/domains/re_act/jobs/chat_job_spec.rb`
Expected: all examples PASS, including every pre-existing one — `content: {}` still holds
for every scenario that doesn't touch analytics (confirmation prompts, ask_user, failures,
plain replies).

- [ ] **Step 6: Rubocop and stage**

```bash
with-rvm bin/rubocop app/domains/re_act/jobs/chat_job.rb spec/domains/re_act/jobs/chat_job_spec.rb
git add app/domains/re_act/jobs/chat_job.rb spec/domains/re_act/jobs/chat_job_spec.rb
```

---

### Task 6: Live smoke — verify the comparison flow end-to-end, re-record cassettes

**Files:**
- Modify: `spec/domains/re_act/integration/assistant_agent_analytics_smoke_spec.rb`

**Interfaces:**
- Consumes: everything from Tasks 1–5 — this is the end-to-end verification that the
  real model (not a stub) actually issues the paired comparison calls Task 4's prompt
  asks for, and that Task 4's trailing-data insurance line actually keeps that data out
  of the root's staff-facing text (design doc §6's residual risk).
- Produces: nothing further downstream — this is the last task in the plan.

- [ ] **Step 1: Update the stale comment and extend the existing comparison test**

The file's `context "with a revenue report followed by a week-over-week comparison"`
block already exercises the exact risky path (root → analytics delegation → follow-up
"Compare that to last week." on the SAME analytics chat, which reuses the chat row per
`AgentTool#reuse` — this is precisely the "reissue both calls on a follow-up" case Task
4's prompt update is meant to trigger). Replace the block comment above it (currently
lines 19–27, ending "...so this only checks for non-empty, growing CSV data, not a chart
schema.") with:

```ruby
  # Analytics delegation (root -> analytics, spec §7's specialist routing) over one
  # multi-turn chat: a revenue question, then a same-chat follow-up comparison.
  # AnalyticsAgent's analyze tool result is plain CSV (RubyLLMToolAdapter#success_halt
  # passes a String payload through unencoded, not to_json'd) — this proves the tool
  # actually executes for real on each turn of the full delegation round-trip, not
  # just that the envelope contains prose. Also verifies the 2026-07-11 chart design:
  # the follow-up "Compare that to last week" must reissue BOTH the original and the
  # new date_range as analyze calls sharing model/metric/group_by in this SAME turn
  # (ChartDeriver.call only sees one delegation-chat trajectory per turn — see
  # AnalyticsAgent's "Charts (automatic)" prompt section) — and the root's own final
  # text must never leak the trailing chart_hint JSON AgentTool#marshal appends to the
  # analytics tool's observation (design doc §6).
```

Then replace the first `it` block in that context (currently starting `it "answers a
revenue question and a follow-up comparison..."`) with:

```ruby
    it "answers a revenue question and a follow-up comparison, reissuing both date " \
       "ranges as matching analyze calls for the chart, without leaking chart_hint JSON",
      vcr: {match_requests_on: %i[method uri]} do
      chat  = ReAct.spawn(ReAct::AssistantAgent, goal: "What's the revenue this week?", account:)
      first = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(first[:status]).to eq(:completed)

      first_rows = analyze_tool_rows(chat)
      expect(first_rows).not_to be_empty

      second = ReAct.run(chat:, run_at: Time.current.to_f, message: "Compare that to last week.")
      expect(second[:status]).to eq(:completed)

      all_rows = analyze_tool_rows(chat)
      expect(all_rows.size).to be > first_rows.size

      # Scope to the analytics chat's OWN current-turn trajectory (its last user
      # message forward — the redelegation's own turn boundary, set by
      # AgentTool#reuse) via the exact mechanism ChatJob#charts_for uses, so this
      # only sees the SECOND delegation's analyze calls, not the first turn's
      # (which may have had no group_by at all — a plain scalar answer).
      analytics_chat  = chat.sub_chats.find_by(agent: "analytics")
      trajectory      = ReAct::Container[:projection].from(analytics_chat)
      analyze_actions = trajectory.steps.select { |s| s.is_a?(ReAct::Domain::Steps::Action) && s.tool_name == "analyze" }
      group_bys       = analyze_actions.map { |a| a.arguments["group_by"] }.uniq
      date_ranges     = analyze_actions.map { |a| a.arguments["date_range"] }.compact
      expect(group_bys).to eq(["day"]) # every call in the comparison turn groups by day
      expect(date_ranges.uniq.size).to be >= 2 # at least this-week and last-week both present

      expect(second[:message]).not_to match(/chart_hint/i)
      expect(second[:message]).not_to include('"type"')
    end
```

If the `group_bys`/`date_ranges` assertions prove flaky against the recorded cassette (the
live model may phrase the comparison call differently than expected on re-record), that's
signal to strengthen Task 4 Step 4's comparison wording, not to loosen these two — the
two `not_to match(/chart_hint/i)` / `not_to include('"type"')` leak checks and the
`group_bys`/`date_ranges` checks are all load-bearing for this task's purpose.

- [ ] **Step 2: Re-record the cassette against the real models**

Run:
```bash
RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
  spec/domains/re_act/integration/assistant_agent_analytics_smoke_spec.rb
```
Expected: a live network call runs against the real Mistral/DeepSeek endpoints, and the
test passes with a fresh cassette recorded. If the `group_bys`/`date_ranges` assertions
fail because the live model didn't reissue both ranges in one turn, that's a genuine
finding — go back to Task 4 Step 4 and strengthen the comparison-instruction wording
(e.g. make the "reissue that call alongside the new one" sentence more directive), then
re-run this step. Do not weaken the test to hide a real prompt gap — only relax the
group_bys/date_ranges assertions as noted in Step 1 if the SHAPE of a valid comparison
varies in a way the test over-constrained, not to paper over the model failing to compare.

- [ ] **Step 3: Run the whole file once more offline (cassette replay) to confirm stability**

Run: `with-rvm bin/rspec spec/domains/re_act/integration/assistant_agent_analytics_smoke_spec.rb`
Expected: all examples PASS against the newly recorded cassette, no network calls.

- [ ] **Step 4: Run the broader ReAct integration suite to check for unrelated cassette drift**

Run: `with-rvm bin/rspec spec/domains/re_act/integration/`
Expected: all examples PASS. If any OTHER integration smoke spec now fails because the
prompt edits from Task 4 changed AnalyticsAgent's/AssistantAgent's request bodies and that
file also matches on body (check each failing file's `vcr: {match_requests_on: [...]}`),
re-record that file's cassette too with the same `RERECORD_CASSETTES=1 with-rvm bin/rspec
--tag mistral <file>` pattern.

- [ ] **Step 5: Rubocop and stage**

```bash
with-rvm bin/rubocop spec/domains/re_act/integration/assistant_agent_analytics_smoke_spec.rb
git add spec/domains/re_act/integration/assistant_agent_analytics_smoke_spec.rb spec/cassettes/
```

- [ ] **Step 6: Full-suite sanity run**

Run: `with-rvm bin/rake` (or `bin/rake -m` for parallel) to confirm nothing else in the
app regressed (lint, all specs).
Expected: green. This is the final task — once this passes, the feature is complete:
`ReAct::AnalyticsAgent` produces chart data, `ReAct::ChatJob` attaches it to
`content.charts`, and `AnalyticsChart.jsx` renders it with no frontend changes.
