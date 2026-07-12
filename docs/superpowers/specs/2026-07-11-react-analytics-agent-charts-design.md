# ReAct `AnalyticsAgent` Chart Output — Design

**Date:** 2026-07-11
**Status:** Approved
**Related:** docs/superpowers/specs/2026-07-06-re-act-assistant-agents-design.md (§7 deferred
this pending "a host UI that consumes ReAct envelopes" — now true, see §1),
docs/superpowers/specs/2026-07-10-react-analyze-aggregation-tool-design.md (the `analyze` engine
this design extends), `docs/re_act/re_act_specification_v2.md` (§10 envelope/output_schema,
§10.4 sub-agent marshalling), `app/domains/assistant/services/chart_deriver.rb` /
`chart_builder.rb` (the sibling this design ports, not reuses).

## 1. Problem

`ReAct::AnalyticsAgent` answers report/breakdown questions with the `analyze` tool but
only ever returns prose — group_by results ("revenue by day", "top services") are exactly
the shape `AnalyticsChart.jsx` renders for `Assistant::DeskAgent` today, but nothing
produces that shape for ReAct. The agent's own comment called this out as deferred until
a host UI consumes ReAct envelopes; `ReAct::ChatJob` now drives live staff chat in
production (`app/domains/assistant/channels/chat_channel.rb`), so that precondition is
met.

`AnalyticsAgent` is a delegated sub-agent (`ReAct::AssistantAgent` roots the conversation
and delegates to it), and its `analyze` tool is a from-scratch ReAct-native engine with no
relationship to `Assistant::Analytics` (by design, per the 2026-07-10 spec). So neither
`Assistant::ChartDeriver`/`ChartBuilder` nor `Assistant::Tools::Analyze`'s tool-call shape
can be reused directly — this design ports the same pattern onto ReAct's own primitives:
`ReAct::Tools::Analyze::Spec`/`Runner`, the chat delegation tree, and the
`output_schema`/`TrajectoryProjection` structured-data mechanism.

## 2. Decision summary (user-approved)

- **Full comparison parity with `DeskAgent`.** Two `analyze` calls sharing
  `[model, metric, group_by]` but differing `date_range` merge into one two-series
  comparison chart, same as `Assistant::ChartDeriver`. `AnalyticsAgent`'s prompt gains
  DeskAgent-style comparison instructions to elicit the paired calls.
- **`chart_hint` (type/emphasis) via `output_schema`.** `AnalyticsAgent` declares an
  `output_schema` with an optional `chart_hint: {type, emphasis}` field, read by the host
  directly off the sub-agent's own chat via `TrajectoryProjection`/`Container[:projection]`
  — not by asking the root to relay it in text (see §5).
- **Standalone `ReAct::Chart*`.** New, self-contained module under
  `app/domains/re_act/charts/`. Zero changes to `Assistant::ChartDeriver`/`ChartBuilder`.
- **Prompt update.** A short "Charts (automatic)" note (mirroring DeskAgent's), the
  comparison-call instruction, and a one-line defense against the trailing schema-JSON
  leak described in §6.
- **Numbers are always server-recomputed**, never taken from the model's own `analyze`
  tool-call *result* — the chart builder replays each series' tool-call *arguments*
  through `Spec`/`Runner` fresh, matching this codebase's existing "never invent/trust a
  number" rule (see `AnalyticsAgent`'s own prompt, `Assistant::ChartBuilder`'s header
  comment).

## 3. File layout

```
app/domains/re_act/agents/tools/analyze/runner.rb     # MODIFIED — add raw_values
app/domains/re_act/agents/analytics_agent.rb           # MODIFIED — output_schema, prompt
app/domains/re_act/charts/chart_types.rb               # NEW — ReAct::ChartTypes
app/domains/re_act/charts/chart_directive.rb           # NEW — ReAct::ChartDirective
app/domains/re_act/charts/chart_series_spec.rb         # NEW — ReAct::ChartSeriesSpec
app/domains/re_act/charts/chart_deriver.rb             # NEW — ReAct::ChartDeriver
app/domains/re_act/charts/chart_builder.rb             # NEW — ReAct::ChartBuilder
app/domains/re_act/jobs/chat_job.rb                     # MODIFIED — attach content[:charts]
```

`charts/` is a new top-level subdirectory of `app/domains/re_act/`, sibling to `agents/`,
`jobs/`, `models/`, `services/`. `config/application.rb` pushes EVERY immediate subdirectory
of a domain root as its own Zeitwerk autoload root mapped directly to the domain's namespace
(`Rails.autoloaders.main.push_dir(subdir, namespace: ReAct)` for each) — the same mechanism
that makes `models/chat.rb` resolve to `ReAct::Chat` rather than `ReAct::Models::Chat`. A
`charts/` subdirectory is no exception: files directly inside it resolve to flat `ReAct::`
constants, not `ReAct::Charts::`. Hence the flat `ReAct::Chart*` naming throughout this
design (verified against `config/application.rb`'s domain-loading loop) — it also happens to
exactly mirror `Assistant::ChartDeriver`/`Assistant::ChartBuilder`'s own naming, just under a
different top-level namespace. This directory holds host/care_connect-specific rendering
logic, not part of the engine-agnostic `Domain`/`Application`/`Infrastructure` layers under
`services/` (mirrors why `Assistant::ChartDeriver`/`ChartBuilder` live in
`app/domains/assistant/services/`, not inside a generic library).

## 4. `Runner` change — expose raw magnitude

`ReAct::Tools::Analyze::Runner.finalize` (`runner.rb:129`) currently money-formats each
group's value and discards the raw number:

```ruby
rows = ordered.first(validated.limit).map do |key, value|
  [key.to_s, money ? Money.new(value.to_i, curr).format : value]
end
{metric:, group_key:, groups: rows, truncated:, recorded_at:}
```

Add one additive key, computed from the same pre-format `ordered` list already in memory:

```ruby
raw_values = ordered.first(validated.limit).map { |key, value| [key.to_s, value.to_f] }
{metric:, group_key:, groups: rows, raw_values:, truncated:, recorded_at:}
```

`groups:` (and therefore `Tools::Analyze#render_csv`/CSV output, what the model sees) is
byte-for-byte unchanged — `raw_values` is a new key nothing existing reads. `ReAct::ChartBuilder`
zips `groups` (formatted `__display` string) with `raw_values` (numeric `magnitude`) by
index — both are built from the same `ordered.first(limit)` slice in the same order, so
index-pairing is safe without a key-based join (which could collide/misalign if a
`belongs_to`/`line_item` group ever produced duplicate labels).

## 5. `AnalyticsAgent` `output_schema`

```ruby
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

  # ...
  output_schema OutputSchema
end
```

Same primitives DeskAgent's inline `schema do...end` already uses (`object`/nested block
— confirmed shared DSL, `ruby_llm-schema` gem's `dsl/complex_types.rb`), just declared as
a `RubyLLM::Schema` subclass per `output_schema`'s existing contract
(`app/domains/re_act/README.md`'s `WeatherOutputSchema` example).

**Why this doesn't need to survive the trip through the root's text answer.** Per spec
§10.4, `AgentTool#marshal` (`agent_tool.rb:153`) turns a completed child's envelope into
the parent's *observation string* (`"#{final.text}\n#{final.data.to_json}"`) — that's for
the parent LLM to read while composing its own reply, and `AssistantAgent` has no
`output_schema` of its own, so `chart_hint` would otherwise be lost the moment the root
writes its free-text answer. Instead, `ReAct::ChatJob` reads it directly off the
**analytics chat's own persisted final message** — the same durable `content_raw` JSON
column `TrajectoryProjection.final_answer_for` already parses
(`infrastructure/persistence/trajectory_projection.rb:64`), via the exact call
`AgentTool#marshal` itself uses internally: `Container[:projection].from(chat).final_answer`.
This is existing, proven plumbing — not new machinery — just called from `ChatJob` instead
of from inside `AgentTool`.

## 6. Known trade-off: trailing JSON in the root's observation

Once `AnalyticsAgent` returns a non-empty `chart_hint`, `AgentTool#marshal` appends
`final.data.to_json` after the specialist's prose for every chart-worthy answer — visible
to `AssistantAgent`'s own reasoning as part of the `analytics` tool's observation. This is
existing framework behavior (`marshal` has no per-agent opt-out), not something this
design changes. Every other specialist already returns clean prose-only observations
today; analytics becomes the first with a non-empty `data` tail.

Mitigation: one line added to `AssistantAgent`'s role prompt — a specialist's answer may
carry trailing structured data after the prose; write your own summary from the prose,
never quote or repeat the trailing data verbatim. `AssistantAgent` runs `deepseek-v4-pro`
(chosen for strong instruction-following, see the model comment in `assistant_agent.rb`),
so the residual risk is low. If live smoke testing (§9) shows leakage into staff-facing
text, the follow-up fix is a core `AgentTool#marshal` change to suppress specific
framework-reserved data keys from the parent-facing string while keeping them queryable —
deferred unless proven necessary.

## 7. `ReAct::ChartDeriver` / `ReAct::ChartBuilder`

### 7.1 Value objects (`chart_types.rb`, `chart_directive.rb`, `chart_series_spec.rb`)

```ruby
module ReAct
  module ChartTypes
    include Dry.Types()
  end
end
```

```ruby
module ReAct
  class ChartSeriesSpec < Dry::Struct
    attribute :label, ChartTypes::Strict::String
    attribute :model, ChartTypes::String.optional.default(nil)   # see §7.2 — nil, not raise, on a bad call
    attribute :metric, ChartTypes::String.optional.default(nil)
    attribute :group_by, ChartTypes::Strict::String
    attribute :filters, ChartTypes::String.optional.default(nil)
    attribute :date_range, ChartTypes::String.optional.default(nil)
  end
end
```

```ruby
module ReAct
  class ChartDirective < Dry::Struct
    attribute :type, ChartTypes::Strict::String        # "bar" | "line"
    attribute :title, ChartTypes::Strict::String
    attribute :series, ChartTypes::Array.of(ChartSeriesSpec)
  end
end
```

Mirrors the established pattern for "typed value object passed between layers" already
used for `Domain::Steps::{Thought,Action,Observation,FinalAnswer}` — a local `ChartTypes`
module rather than reusing `ReAct::Domain::Types`, since `Domain::` is deliberately
engine-agnostic and these structs are care_connect/chart-specific. Plain kwargs
constructors throughout (no `dry-initializer` — unused anywhere in this codebase,
including ReAct's own DI-heavy files like `AgentTool`).

### 7.2 `ChartDeriver.call(tool_calls:, hint: nil) → Array<ChartDirective>`

Direct port of `Assistant::ChartDeriver`, operating on `ReAct::ToolCall` records (or raw
argument hashes) instead of `Assistant::ToolCall`:

- `chartable?(args) = args["group_by"].present?` — no `mode` check (unlike Assistant's;
  `ReAct::Tools::Analyze` has no records mode, that's `Tools::Query`'s job entirely).
- Group chartable calls by `[model, metric-or-"count", group_by]`; each group becomes one
  `ChartDirective`, one `ChartSeriesSpec` per call in the group (2 calls differing only by
  `date_range` ⇒ one `ChartDirective` with 2 `ChartSeriesSpec`s ⇒ comparison chart).
- `type`: `hint&.dig("type")` if it's `"bar"`/`"line"`, else `TIME_GROUPS = %w[day hour]`
  inference (`day`/`hour` group_by → `"line"`, else `"bar"`).
- `title`/series `label` derivation (metric humanization, `date_range` → range label)
  ports `Assistant::ChartDeriver#title_for`/`#metric_label`/`#range_label` verbatim —
  same string logic, no ReAct-specific difference.

**Per-call construction is guarded.** Tool-call arguments are LLM-supplied and can be
malformed (e.g. a missing `model` on a multi-model agent despite the schema marking it
required) — a bare `ChartSeriesSpec.new(...)` would raise `Dry::Struct::Error` on a bad
shape. Unlike `ChartBuilder`'s per-series `rescue` (§7.3), a raise here would happen
*before* any `ChartDirective` exists, and only `ChatJob`'s outer rescue (§8) would catch
it — silently dropping every chart for the whole turn over one bad call, not just the
offending series. So `chartable?`'s filtering is followed by a per-call
`ChartSeriesSpec.new(...)` wrapped in its own
`rescue Dry::Struct::Error, Dry::Types::CoercionError then nil`, and `filter_map` drops
just that entry — one malformed call degrades to "one fewer series," never "zero charts
this turn." `model` is `ChartTypes::String.optional.default(nil)` (not `Strict`) so a
genuinely missing model is a normal nil, not a raise; `ChartBuilder`'s existing
`Registry.fetch(nil)` → `Spec.call(entry: nil, ...)` → rescued `nil` (§7.3) already
handles that case gracefully further downstream.

### 7.3 `ChartBuilder.call(directives:) → Array<Hash>`

Direct port of `Assistant::ChartBuilder`'s row-merging (day-offset alignment for
`day`-grouped comparisons, else by-key; `x_label`/`assign_cell` unchanged), with
`compute_series` replaced:

```ruby
def compute_series(series)
  entry  = ReAct::Tools::Analyze::Registry.fetch(series.model)
  result = ReAct::Tools::Analyze::Spec.call(
    entry:, metric: series.metric, group_by: series.group_by,
    filters: series.filters, date_range: series.date_range
  )
  return nil if result.error

  finalized = ReAct::Tools::Analyze::Runner.call(result.query)
  groups    = finalized[:groups].zip(finalized[:raw_values]).map do |(key, display), (_key, magnitude)|
    {key:, value: display, magnitude:}
  end
  return nil if groups.blank?

  {label: series.label, group_by: series.group_by, range_start: result.query.date_range&.begin&.to_date, groups:}
rescue => e
  Rails.logger.warn("[ReAct::ChartBuilder] #{e.class}: #{e.message}")
  nil
end
```

Same plain-`nil`-on-failure idiom as `Assistant::ChartBuilder#compute_series` and as the
sibling `ReAct::Tools::Analyze::Spec.call` itself (`Struct.new(:query, :error)`, not
`Dry::Monads::Result` — this code never crosses a `Domain::Ports::Tool` boundary, so it
doesn't adopt the monadic contract that boundary requires). Output is the same plain
`{type:, title:, x_key: "x", series: [...], rows: [...]}` hash shape
`Assistant::ChartBuilder` produces — `AnalyticsChart.jsx` needs zero changes.

`day_comparison?`/`merge_by_day_offset`/`merge_by_key`/`x_label`/`assign_cell` port with
no logic changes — they're already generic over `{key:, value:, magnitude:}` groups, not
coupled to `Assistant::Analytics`.

## 8. `ReAct::ChatJob` wiring

In `final_reply_for` (`chat_job.rb:147`), before building the reply hash:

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

def charts_for(chat)
  directives = analytics_chats_this_turn(chat.root).flat_map do |analytics_chat|
    trajectory = Container[:projection].from(analytics_chat)
    calls      = trajectory.steps.select { |s| s.is_a?(Domain::Steps::Action) && s.tool_name == "analyze" }
    hint       = trajectory.final_answer&.data&.dig("chart_hint")
    ReAct::ChartDeriver.call(tool_calls: calls.map(&:arguments), hint:)
  end
  ReAct::ChartBuilder.call(directives: directives)
rescue => e
  Rails.logger.warn("[ReAct::ChatJob] chart build failure — #{e.class}: #{e.message}")
  []
end

# Delegation tool_calls named "analytics", made on the root THIS turn, resolved to
# their spawned/reused child chat via spawning_tool_call_id — the exact lookup
# AgentTool#find_or_spawn itself uses, so it's correct even across redelegation
# within one turn (the FK always points at the currently-valid child).
def analytics_chats_this_turn(root_chat)
  boundary_id = root_chat.messages.by(:user).untagged.order(:created_at, :id).last&.id || 0
  ReAct::ToolCall
    .joins(:message)
    .where(name: ReAct::AnalyticsAgent.agent_name)
    .where(assistant_messages: {assistant_chat_id: root_chat.id, id: boundary_id..})
    .filter_map { |tool_call| ReAct::Chat.find_by(spawning_tool_call_id: tool_call.id) }
end
```

Only fires on a `:completed` envelope with a chart-worthy delegation — a turn that never
touches `analytics` yields an empty `directives` array, `ChartBuilder.call` returns `[]`,
`compact_blank` drops the empty `charts:` key entirely, and `content` stays `{}` exactly
as it does today for every non-analytics turn. `suspension_reply_for` is untouched —
charts only ever attach to a completed final answer, never a confirmation/ask prompt.

## 9. Testing plan

- **`Runner` spec** — `raw_values` present, correctly ordered/paired with `groups`;
  existing CSV-facing assertions (`Tools::Analyze` output) unchanged.
- **`ReAct::ChartDeriver` spec** — chartable filter (`group_by` presence), merge-by-
  `[model,metric,group_by]` (two calls differing only in `date_range` → one
  `ChartDirective`, two `ChartSeriesSpec`s), `TIME_GROUPS` bar/line inference,
  `chart_hint.type` override, a malformed call skipped without raising.
- **`ReAct::ChartBuilder` spec** — single-series chart, two-series day-offset
  comparison, bar vs. line by `group_by`, a failing series dropped without killing the
  chart (partial `Spec` error, empty groups), empty directives → `[]`.
- **`ReAct::ChatJob` integration spec** — a turn delegating to `analytics` with a
  `group_by` call → broadcast reply's `content.charts` matches the shape
  `AnalyticsChart.jsx` expects; a non-analytics turn → no `charts` key; a chart-builder
  exception → text still delivers, no `charts` key, warning logged; a redelegation to
  `analytics` within one turn → only the current (post-redelegation) chat's `analyze`
  calls chart, not the earlier ones.
- **Live smoke (VCR)** — at least one comparison-request run (mirrors the project's
  existing "verify prompt changes with ~3 live smoke runs" convention) confirming
  `AnalyticsAgent` actually issues two `date_range`-only-differing calls rather than one
  call or a hallucinated single-range comparison, and confirming `AssistantAgent`'s
  final text doesn't leak the trailing `chart_hint` JSON (§6).

## 10. Out of scope for this pass

- Changes to `Assistant::ChartDeriver`/`ChartBuilder`/`AnalyticsChart.jsx` — none needed.
- Chart support for `BookingAgent`/`SessionAgent`/`ClerkAgent` — none of them carry the
  `analyze` tool today; the `ChatJob`-level design would pick up any future agent that
  does, for free, without further changes (the lookup keys on tool_call `name`, not a
  hardcoded agent reference — only `analytics_chats_this_turn`'s `where(name: ...)` is
  analytics-specific, and generalizing it to "any delegate whose child ran `analyze`" is
  a trivial follow-up, not attempted here).
- Core `AgentTool#marshal` changes to suppress `chart_hint` from the parent-facing
  observation string — deferred per §6 unless live testing proves it necessary.
