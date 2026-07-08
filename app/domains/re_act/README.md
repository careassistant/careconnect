# ReAct

A framework-agnostic ReAct (Thought → Action → Observation) loop, implemented as an
application service on top of `ruby_llm`. `ReAct` itself knows nothing about
care_connect's domain models beyond the `Chat`/`Message`/`ToolCall` rows it persists
to — every run is a Postgres-backed state machine, so a run can suspend for a human
(confirmation, a clarifying question, an operator pause) and resume later from exactly
where it left off, driven by a host-owned job (`ReAct::AgentRunJob`). The host
integrates at two seams: the job boundary and the result envelope described below.

Full semantics (state machine, invariants, delegation/descent, error taxonomy) live in
the spec: `docs/re_act/re_act_specification_v2.md`. This README is a working-developer
guide to the parts you touch day to day — it is not a substitute for the spec.

## Defining an agent

Subclass `ReAct::Agents::Base`. Declaring `agent_name` registers the class so
`chats.agent` (a class-name string) can `constantize` it back on resume
(`app/domains/re_act/services/agents/base.rb`, `spec/support/re_act_demo.rb`):

```ruby
class WeatherAgent < ReAct::Agents::Base
  agent_name  "weather"
  description "Looks up current weather for a city"
  model       "mistral-small-latest"
  role        "You are a weather assistant. Use your tools to answer."
  elicitation ReAct::Elicitation::ZERO_BUDGET
  tool WeatherLookupTool.new
  policy max_steps: 6
end
```

- `elicitation` is **required** — there is no default. `ReAct::Elicitation::ZERO_BUDGET`
  (`app/domains/re_act/services/elicitation.rb`) is the "never ask" prompt; write your
  own budgeted policy string otherwise (see `ReActDemo::AskerAgent` in
  `spec/support/re_act_demo.rb` for a 1-question example).
- `tool` registers one `ReAct::Domain::Ports::Tool` instance per call — a tool must
  implement `name`, `description`, `schema`, and `call(context:, **args)`
  (`app/domains/re_act/services/domain/ports/tool.rb`).
- `sub_agent(name, description: nil, confirmable: false)` wires a whole other
  registered agent in as a delegation tool (`AgentTool`) instead of a leaf tool — see
  `ReActDemo::OrchestratorAgent` in `spec/support/re_act_demo.rb`.
- `policy(**options)` builds a `ReAct::Domain::Policy` (`max_steps`, `max_depth`,
  `step_timeout`, breaker thresholds).
- `output_schema` (optional) declares a `RubyLLM::Schema` for the agent's final turn —
  see below.

## The envelope contract

Every run — root or sub-agent — returns one hash shape from
`ReAct::Domain::AgentResult#to_h`: `{ status:, message:, options:, **data }`
(`app/domains/re_act/services/domain/agent_result.rb`,
`app/domains/re_act/services/application/envelope_builder.rb`). `status`, `message`,
and `options` are reserved — a `data` key colliding with any of them raises
`ReAct::Domain::Errors::ReservedKeyCollision`
(`spec/domains/re_act/application/envelope_builder_spec.rb`).

| `status` | terminal? | `options` | typical `data` |
|---|---|---|---|
| `completed` | yes | `[]` | `chat_id`, agent-declared `output_schema` fields |
| `failed` | yes | `[]` | `reason` (`:llm_error`/`:max_steps`/`:max_depth`/`:circuit_open`/`:invalid_state`), `details` |
| `awaiting_confirmation` | resumable | Approve/Deny | `chat_id`, `pending_chat_id`, `chain`, `pending_tool`, `pending_args` |
| `awaiting_input` | resumable | model-proposed (or `[]`) | `chat_id`, `pending_chat_id`, `chain`, `question` |
| `paused` | resumable | Resume/Cancel | `chat_id` |
| `halted` | yes | `[]` | `chat_id`; `reason: :superseded` when fenced out by a newer run |
| `closed` | yes | `[]` | `chat_id` |
| `running` | no | `[]` | a valid `AgentResult` status reserved for future async polling — `EnvelopeBuilder` never produces it today (every path above is a synchronous return) |

(`blocked` is a *chat* status used internally during delegation cascades, never an
envelope status — the envelope always speaks from the root chat's perspective.)

### `output_schema` and the `message` convention

Declaring `output_schema` with a `RubyLLM::Schema` subclass runs the agent's final
turn `with_schema`; every parsed field **other than `message`** flattens into the
envelope's `data` (and therefore its top level) — `message` itself becomes the
envelope's `message` (`app/domains/re_act/services/infrastructure/persistence/trajectory_projection.rb`,
`app/domains/re_act/services/application/prompt.rb`'s `SCHEMA_NOTE`). Every declared
schema must include a `message` string property:

```ruby
class WeatherOutputSchema < RubyLLM::Schema
  string :message, description: "Human-readable summary"
  number :temperature_c, description: "Current temperature in Celsius"
end

class WeatherReportAgent < ReAct::Agents::Base
  agent_name    "weather_report"
  description   "Reports current weather with structured data"
  model         "mistral-small-latest"
  role          "You are a weather assistant."
  elicitation   ReAct::Elicitation::ZERO_BUDGET
  output_schema WeatherOutputSchema
end
```

A completed run of `WeatherReportAgent` returns
`{status: :completed, message: "...", options: [], chat_id: 91, temperature_c: 18.5}`
(same pattern as `spec/domains/re_act/application/envelope_builder_spec.rb`'s
"splats a schema'd final answer's data alongside chat_id"). If a schema omits
`message`, the whole parsed payload falls back to raw JSON as `text` — a
degraded-but-safe default, not a crash.

## Running an agent

Spawn a pending root chat, then hand it to the host-owned job:

```ruby
chat = ReAct.spawn(WeatherAgent, goal: "what's the weather in Paris?", account:)
ReAct::AgentRunJob.perform_later(account.id, chat_id: chat.id, run_at: Time.current.to_f)
```

(`ReAct.spawn` — `app/domains/re_act/re_act.rb`; verified in
`spec/domains/re_act/facade_spec.rb`'s ".spawn" example. `AgentRunJob#perform` —
`app/domains/re_act/jobs/agent_run_job.rb`; verified in
`spec/domains/re_act/jobs/agent_run_job_spec.rb`.)

To pick a conversation back up instead of spawning a new one, ask for the
account's latest engaged root chat — via the facade or the agent-class sugar:

```ruby
chat = ReAct.find_chat(WeatherAgent, account:)   # or WeatherAgent.find_chat(account:)
```

Returns `nil` when nothing engaged exists (closed/failed/error chats and
sub-chats are never returned); staleness policy — when to `close!` an old
chat and spawn fresh — stays with the host (see
`Assistant::ReActAssistantChatJob#resolve_chat` for an example).

For an open-ended conversational root (that same job), spawn with a static
descriptor goal and pass every staff message — including the first — as
`ReAct.run(message:)`: the persisted user turn makes the session skip
`ask(goal)`, so a root chat's frozen `goal` column never reaches the model
and can't go stale as "current intent".

`run_at` is stamped at enqueue time and doubles as the fencing token: a stale delivery
(superseded by a newer enqueue) exits silently without writing state (spec §8.2).

When a run suspends (`awaiting_confirmation`, `awaiting_input`, or `paused`), resume it
by enqueueing the same job again against the **same root chat id**, passing `message:`
and a fresh `run_at`:

```ruby
ReAct::AgentRunJob.perform_later(account.id, chat_id: chat.id, run_at: Time.current.to_f, message: "approve")
```

On a parked chat the message is applied as the decision; it is never LLM-authored — it comes from whatever surface presented the
envelope's `options` to a human (`approve`/`deny` for confirmations, `resume`/`cancel`
for pauses, free text or a proposed option's `value` for `awaiting_input`). See
`spec/domains/re_act/jobs/agent_run_job_spec.rb` ("forwards a decision on resume
enqueues") and `spec/domains/re_act/integration/cascade_spec.rb` for full
confirm/deny/resume round-trips, including multi-level delegation cascades.

## Instrumentation

Five `ActiveSupport::Notifications` events, namespaced `re_act.*`. Each wraps existing
logic in place — no behavior change when nothing subscribes.

| Event | Fired where | Payload |
|---|---|---|
| `re_act.run` | `AgentRunJob#perform`, wrapping `ReAct.run` | `chat_id, agent_name, run_at, message, status` |
| `re_act.gate` | `RubyLLMToolAdapter#suspend?`, on a confirmation-gate decision | `chat_id, tool_name, decision` (`:proceed`/`:suspend`) |
| `re_act.tool_call` | `RubyLLMToolAdapter#instrumented_execute`, after a tool runs | `chat_id, tool_name, success` |
| `re_act.breaker_trip` | `RunAgent#advance` (run-level) and `RubyLLMToolAdapter#breaker_open?` (tool-level) | `chat_id, scope` (`:run`/`:tool`), `tool_name` (nil for run-level) |
| `re_act.delegate` | `AgentTool#call`, spawning/resuming a child | `parent_chat_id, child_chat_id, agent_name` |

```ruby
ActiveSupport::Notifications.subscribe("re_act.gate") do |*, payload|
  Rails.logger.info("[ReAct] gate decision=#{payload[:decision]} tool=#{payload[:tool_name]}")
end
```

(Verified against the actual instrumentation call sites: `app/domains/re_act/jobs/agent_run_job.rb`,
`app/domains/re_act/services/infrastructure/tools/ruby_llm_tool_adapter.rb`,
`app/domains/re_act/services/application/run_agent.rb`,
`app/domains/re_act/services/infrastructure/tools/agent_tool.rb`. Payload assertions
in `spec/domains/re_act/jobs/agent_run_job_spec.rb` — "fires re_act.run with the
envelope status merged into the payload".)

No subscribers ship in this domain today — this table is the integration point for
whatever host-side observability consumes these events next.

## Testing

- `spec/support/re_act_fakes.rb` — `FakeChat`, `FakeChatSession`, `ScriptedWorld`: pure
  Ruby doubles for fast, no-DB `RunAgent` specs.
- `spec/support/re_act_scripted.rb` — `ReActScripted::Session`, a real `ChatSession`
  that persists exactly what `ruby_llm` would (assistant + `ToolCall` rows, then the
  real `RubyLLMToolAdapter` execution) driven by a scripted turn list, keyed by agent
  class name — no LLM involved. Used for integration specs like
  `spec/domains/re_act/integration/cascade_spec.rb`.
- `spec/support/re_act_demo.rb` — `ReActDemo::DemoAgent`, `OrchestratorAgent`,
  `AskerAgent` and their tools: neutral fixtures for live-LLM VCR-recorded specs
  (`spec/domains/re_act/integration/phase3_smoke_spec.rb`,
  `phase4_smoke_spec.rb`, `elicitation_eval_spec.rb`).
- `spec/support/shared_examples/re_act_tool_port.rb` — `it_behaves_like "a ReAct tool
  port"`: the `Ports::Tool` contract (non-blank `name`/`description`, a `schema` hash
  that never declares the reserved `context` param, boolean `confirmable?`/`allowed?`)
  every tool and `AgentTool` must satisfy. See
  `spec/domains/re_act/infrastructure/agent_tool_spec.rb` or
  `spec/domains/re_act/domain/ports_spec.rb` for usage — it expects `tool` and
  `tool_context` `let` bindings.
