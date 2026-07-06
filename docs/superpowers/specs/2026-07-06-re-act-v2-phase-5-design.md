# ReAct v2 Module — Phase 5 Design (Hardening)

**Date:** 2026-07-06
**Source spec:** `docs/re_act/re_act_specification_v2.md` (v2.2) — the authority for all semantics.
**Predecessors:** `2026-07-05-re-act-v2-implementation-design.md` (Phases 0–2, delivered),
`2026-07-05-re-act-v2-phase-3-design.md` (Phase 3, delivered — #177),
`2026-07-06-re-act-v2-phase-4-design.md` (Phase 4, delivered — #178).
Where documents conflict, the spec wins on semantics; this document wins on packaging.

This is the **final phase** in the spec §12 delivery plan.

---

## 1. Context & Decisions

Phases 0–4 deliver the full loop, persistence, and delegation/cascade tree — the module
runs live, suspends, resumes, and delegates. Three things spec §12 assigns to Phase 5
remain unbuilt: `output_schema` is DSL passthrough only (no `with_schema` wiring), there
is no `ActiveSupport::Notifications` instrumentation (or the host-notification hook the
Phase 3 plan explicitly deferred here), and the elicitation contract (spec §9.3's four
required elements) is unchecked beyond a non-blank string.

**Decisions made in this brainstorm:**

1. **Scope is core hardening only.** Pipelines (§7.5) and the host-app generator for
   `AgentRunJob` are deferred until the `re_act`-based `assistant_agent` consumer exists
   to design them against — building either speculatively now has no concrete
   requirements to shape them against (YAGNI). See
   `memory/project_react_v2_phase5_scope.md` for the standing note.
2. **`output_schema`'s prose/data split uses a reserved `message` field**, not a second
   LLM call. Investigated `ruby_llm` 1.14.1 source directly (`chat.rb#complete`,
   `active_record/chat_methods.rb#prepare_content_for_storage`): `with_schema` sends the
   schema on every completion, and once the model stops calling tools its response
   `content` is replaced wholesale with the parsed Hash — there is no free-form prose
   left alongside it in that turn. The convention: every `output_schema` must declare a
   `message` string property for the human-readable summary; the rest of the parsed hash
   flattens into the envelope's `data`. One LLM call, matches the gem's actual mechanics,
   documented in the README this phase also delivers.
3. **"Host notification wiring"** (the illustrative `Notifier`/`Broadcast`/`Alerting`
   classes in spec §8.1) is subsumed into the instrumentation work below rather than
   built as-is: those are host-app stand-ins with no concrete consumer yet. Firing
   `ActiveSupport::Notifications` events from `AgentRunJob` (replacing its current bare
   `Rails.logger.info`) gives any future consumer a subscribe point without us inventing
   UI-specific classes prematurely.
4. **Elicitation contract enforcement is heuristic, at `Registry.lint!` boot-time**, not
   semantic verification — consistent with how `elicitation_prompt` is already only
   structurally validated (non-blank) at the `AgentConfig` level. A textual smell-test
   for the four §9.3 elements (ask-vs-assume boundary, ask-before-act framing, options
   discipline, a stated budget) is enough to catch an accidental one-liner prompt without
   pretending to verify prompt semantics.

**Standing decisions carried forward:** owner is `Account`; shared `assistant_*` tables;
GoodJob/ActiveJob; tenant-scoped Redis fence keys; demo agents stay neutral in spec
support (no care_connect domain coupling).

## 2. Layout (additions/changes this phase)

```
app/domains/re_act/
├── README.md                              # new — usage guide (§6)
├── jobs/
│   └── agent_run_job.rb                   # + re_act.run instrumentation
├── re_act.rb                               # final_answer_for returns the FinalAnswer step
└── services/
    ├── agents/
    │   └── registry.rb                    # + ensure_elicitation_contract! lint check
    ├── application/
    │   ├── envelope_builder.rb            # accepts FinalAnswer step, splats .data
    │   ├── prompt.rb                      # SCHEMA_NOTE mentions the `message` field
    │   └── run_agent.rb                   # + re_act.breaker_trip instrumentation (run-level)
    ├── domain/
    │   ├── errors.rb                      # + MissingElicitationContract
    │   └── steps/final_answer.rb          # + data attribute
    └── infrastructure/
        ├── llm/acts_as_chat_session.rb    # + with_schema wiring
        ├── persistence/trajectory_projection.rb  # reads content_raw for schema'd finals
        └── tools/
            ├── agent_tool.rb              # + re_act.delegate instrumentation, #marshal carries data (§3.5)
            └── ruby_llm_tool_adapter.rb   # + re_act.gate / re_act.tool_call / re_act.breaker_trip (tool-level) instrumentation
```

`FailureBreaker` itself (`domain/failure_breaker.rb`) stays untouched — it is a pure
domain service (spec §4.8, "no mutable state") with no `chat_id` to report and no infra
dependency to add. Both breaker-trip instrumentation sites live at its *callers*, which
already hold `chat_id`: `RunAgent#advance` for the run-level trip (`breaker.check_run`),
`RubyLLMToolAdapter#breaker_open?` for the per-tool trip (`breaker.open_for?`).

No schema migration — `assistant_messages.content_raw` (`json` column, confirmed in
`db/schema.rb:178`) already exists, unused, from the `ruby_llm:install` generator run in
Phase 3.

Dependency rule: unchanged. Instrumentation call sites stay inside `infrastructure/`
and `jobs/`; `ActiveSupport::Notifications.instrument` wraps existing logic in place, it
does not move domain logic into infrastructure or vice versa.

## 3. `output_schema` runtime wiring

### 3.1 Wiring the schema onto the chat

`ActsAsChatSession#wire!` gains one line, guarded like the existing `needs_instructions?`
guard:

```ruby
def wire!
  @chat.with_instructions(Application::Prompt.system_for(@config)) if needs_instructions?
  @chat.with_schema(@config.output_schema) if @config.output_schema
  @chat.on_tool_call { |tool_call| @current_tool_call_id = tool_call.id }
  @chat.with_tools(*adapters, replace: true)
  @chat.on_end_message { |message| stamp_tool_success(message) }
end
```

`RubyLLM::Chat#with_schema` is idempotent to call once at wiring time (it just sets
`@schema`, used on every subsequent `complete`) — no per-turn conditional needed. When a
turn is a tool call, ruby_llm ignores the parsed-content branch (`!response.tool_call?`
guard in `chat.rb`); when a turn is the final plain-text-shaped answer, ruby_llm parses it
as JSON and the Rails persistence layer (`chat_methods.rb#prepare_content_for_storage`)
routes a `Hash` into `content_raw` instead of `content` (confirmed by reading both files
directly, per this repo's rule to verify gem behavior before relying on it).

### 3.2 `FinalAnswer` carries structured data

```ruby
class FinalAnswer < Dry::Struct
  attribute :text, Types::NonBlank
  attribute :data, Types::Hash.default({}.freeze)
end
```

### 3.3 Projection reads `content_raw`

`TrajectoryProjection#assistant_steps` currently short-circuits on `message.content.blank?`
before checking whether the message is the trajectory's last one — which would silently
drop a schema'd final answer (its `content` is blank; the payload is in `content_raw`).
New logic:

```ruby
def assistant_steps(message, last:)
  return actions_with_thought(message) if message.tool_calls.any?
  return [final_answer_for(message)] if last && final_content?(message)
  return [] if message.content.blank?

  [Domain::Steps::Thought.new(text: message.content.to_s)]
end

def final_content?(message) = message.content.present? || message.content_raw.present?

def final_answer_for(message)
  return Domain::Steps::FinalAnswer.new(text: message.content.to_s) if message.content_raw.blank?

  raw  = message.content_raw
  text = raw["message"] || raw.to_json
  Domain::Steps::FinalAnswer.new(text: text.to_s, data: raw.except("message"))
end
```

No raise when a schema omits `message` — falling back to the raw JSON as `text` is a
degraded-but-safe default; a missing convention field is a model/prompt-authoring
mistake, not a system fault worth crashing a run over.

### 3.4 Facade and envelope

`re_act.rb#final_answer_for` (private helper, name collision with the projection helper
above is fine — different modules) returns the `FinalAnswer` step itself:

```ruby
def final_answer_for(result, chat)
  return nil unless result.success? && result.value!.is_a?(Domain::RunOutcome::Completed)

  Container[:projection].from(chat).final_answer
end
```

`EnvelopeBuilder#call` takes the step instead of a bare string:

```ruby
def call(result, chat_id:, final_answer: nil, pending: nil)
  case result
  in Success(Domain::RunOutcome::Completed => outcome)
    build(:completed, final_answer&.text.to_s, chat_id: outcome.chat_id, **(final_answer&.data || {}))
  # ... unchanged branches
  end
end
```

Reuses the existing `AgentResult::RESERVED_KEYS` collision guard — a schema field named
`chat_id` or `status` still raises `Errors::ReservedKeyCollision`, unchanged behavior.

### 3.5 Sub-agent marshalling gap (spec §10.4)

Found while tracing `FinalAnswer#data` through to its consumers: `AgentTool#marshal`
(`infrastructure/tools/agent_tool.rb`) currently returns only
`Container[:projection].from(child).final_answer&.text.to_s` — a schema-declaring
sub-agent's structured output is silently discarded on the way into the parent's
observation, contradicting spec §10.4 ("`data` → JSON alongside"). This predates Phase 5
but only becomes reachable once a sub-agent can actually produce `data` (§3.2 above), so
fixing it belongs here:

```ruby
def marshal(child)
  final = Container[:projection].from(child).final_answer
  return "" unless final
  return final.text if final.data.empty?

  "#{final.text}\n#{final.data.to_json}"
end
```

### 3.6 Prompt note

`Prompt::SCHEMA_NOTE` gains the convention:

```ruby
SCHEMA_NOTE = "Your final answer must conform to the declared output schema, " \
              "including a `message` field with your human-readable summary."
```

## 4. Instrumentation via `ActiveSupport::Notifications`

Five events, namespaced `re_act.*`. Each wraps existing logic in place — no new
branching, no behavior change when nothing subscribes.

| Event | Fired where | Payload |
|---|---|---|
| `re_act.run` | `AgentRunJob#perform`, wrapping `ReAct.run` | `chat_id, agent_name, status, run_at, decision` |
| `re_act.gate` | `RubyLLMToolAdapter`, on a confirmation-gate decision | `chat_id, tool_name, decision` (`:proceed`/`:suspend`) |
| `re_act.tool_call` | `RubyLLMToolAdapter#execute`, after a tool runs | `chat_id, tool_name, success` (duration comes free from the notification's own start/finish, not a payload key) |
| `re_act.delegate` | `AgentTool#call`, spawning/resuming a child | `parent_chat_id, child_chat_id, agent_name` |
| `re_act.breaker_trip` | `RunAgent#advance` (run-level, wraps `breaker.check_run`) and `RubyLLMToolAdapter#breaker_open?` (tool-level, wraps `breaker.open_for?`) | `chat_id, scope` (`:run`/`:tool`), `tool_name` (nil for run-level) |

`AgentRunJob#perform` replaces its bare log line:

```ruby
def instrument_run(chat, run_at, decision)
  ActiveSupport::Notifications.instrument(
    "re_act.run", chat_id: chat.id, agent_name: chat.agent, run_at:, decision:
  ) do |payload|
    envelope         = ReAct.run(chat:, run_at:, decision:)
    payload[:status] = envelope[:status]
    envelope
  end
end
```

`clear_fence` and the existing `Rails.logger.info` line stay outside the instrumented
block, called on `instrument_run`'s return value exactly as `perform` calls them today —
"wrap, don't restructure" (below) means the notification's span is just the `ReAct.run`
call, not a redefinition of what the job does around it.

The other four instrument their existing call sites the same way — wrap, don't
restructure. No subscribers ship in this phase; the README documents the events as the
integration point for whatever consumes them next.

## 5. Elicitation contract lint + eval

### 5.1 Lint

`Registry.lint!` gains a fourth check alongside `ensure_no_reserved_params!` and
`detect_cycle`:

```ruby
CONTRACT_MARKERS = {
  "ask-vs-assume boundary" => /assum/,
  "ask-before-act framing" => /\bask\b/,
  "stated budget"          => /budget/
}.freeze

ZERO_BUDGET_PATTERN = /budget:?\s*0\b|never ask/.freeze

def ensure_elicitation_contract!
  catalog.each do |name, klass|
    prompt  = klass.config.elicitation_prompt.downcase
    missing = CONTRACT_MARKERS.reject { |_, pattern| prompt.match?(pattern) }.keys
    missing << "options discipline" if !prompt.match?(ZERO_BUDGET_PATTERN) && !prompt.match?(/option/)
    next if missing.empty?

    raise Errors::MissingElicitationContract,
      "agent '#{name}' elicitation prompt missing: #{missing.join(", ")}"
  end
end
```

This is a textual smell-test, not semantic verification — matching how `elicitation_prompt`
is already only checked for non-blank at the `AgentConfig` level. `Errors::MissingElicitationContract`
is a new entry in `domain/errors.rb`.

**Options discipline is exempted for zero-budget prompts** (`budget: 0` or "never ask") —
spec §9.3's four questions collapse for a policy that never asks: there's nothing to
discipline into ≤ 4 options if no question is ever posed. `ZERO_BUDGET` satisfies the
other three markers as-is (verified by running the regexes against its literal text) and
is exempt from the fourth.

**`ReActDemo::AskerAgent`'s current prompt does NOT satisfy the contract** — verified by
running the regexes against its literal text: it has "ask" and "option" but neither
"assum" nor "budget". This is a real, pre-existing gap against spec §9.3 element 4 (a
stated budget with a spent-budget fallback), not a lint-appeasing formality — the fixture
must be corrected in this phase:

```ruby
elicitation "ELICITATION POLICY\n" \
            "Ask at most ONE question, only when the target city is missing or " \
            "ambiguous. Propose at most 4 options, each with a short label; free " \
            "text is always allowed. Budget: 1 question. If already spent, proceed " \
            "with an explicit assumption and state it in your final answer."
```

### 5.2 Eval

New `spec/domains/re_act/integration/elicitation_eval_spec.rb`, reusing the existing
`ReActDemo::AskerAgent` fixture with two VCR cassettes:

- **Ambiguous goal** ("find the code for the city" with no city named) → agent asks a
  clarifying question, run suspends `awaiting_input`.
- **Unambiguous goal** ("find the code for Paris") → agent calls `lookup` directly, no
  question, run completes.

This regression-pins the ask-vs-assume boundary per spec §11.4 ("one scenario where
asking is correct and one where it's wrong") and is a copyable template for the host's
real agents (e.g. a future `AccountReviewAgent`-style elicitation eval).

## 6. README

`app/domains/re_act/README.md` — a working-developer guide, not a spec duplicate (links
to `docs/re_act/re_act_specification_v2.md` for full semantics):

1. What the module is/isn't, one paragraph, links to the spec.
2. Minimal agent definition walkthrough on the `Agents::Base` DSL (`agent_name`, `role`,
   `elicitation`, `tool`, `sub_agent`, `policy`, `output_schema`).
3. The envelope contract: status table, reserved keys, the `message`-field convention
   for `output_schema` (§3 above).
4. Enqueuing/resuming a run: `ReAct.spawn` + `AgentRunJob`, decision-bearing resume.
5. The `re_act.*` instrumentation events (§4) as the subscribe-point reference.
6. Testing patterns: `spec/support/re_act_fakes.rb` / `re_act_scripted.rb` /
   `re_act_demo.rb`, and the shared `Ports::Tool` examples.

Written last, after §3–5 land, so every code sample in it is real and tested.

## 7. Testing Summary

- **Domain:** `final_answer.rb` spec covers `data` default and construction with data;
  `errors_spec.rb` (or inline in `registry_spec.rb`) covers `MissingElicitationContract`.
- **Infrastructure:** `acts_as_chat_session_spec.rb` — `with_schema` called iff
  `output_schema` present; `trajectory_projection_spec.rb` — final step built from
  `content_raw` when `content` is blank, `message` key stripped from `data`, fallback to
  `raw.to_json` when `message` is absent.
- **Application:** `envelope_builder_spec.rb` — completed envelope splats `FinalAnswer#data`;
  reserved-key collision still raises for a schema field named `status`/`message`/`options`/`chat_id`;
  `run_agent_spec.rb` — `re_act.breaker_trip` fires with `scope: :run` when the run-level
  breaker opens.
- **Agents:** `registry_spec.rb` — `lint!` raises `MissingElicitationContract` naming the
  missing element(s) for a deliberately bad prompt fixture; passes for all real registered
  prompts.
- **Infrastructure (cont'd):** `agent_tool_spec.rb` — `marshal` includes the child's `data`
  as trailing JSON when present, plain `text` when `data` is empty; `re_act.delegate` fires
  with `parent_chat_id`/`child_chat_id`/`agent_name`.
- **Integration:** new `elicitation_eval_spec.rb` (§5.2); instrumentation specs assert each
  event fires with the documented payload keys (`ActiveSupport::Notifications.subscribe`
  in the spec, assert on captured payload) for `agent_run_job_spec.rb` (`re_act.run`) and
  `ruby_llm_tool_adapter_spec.rb` (`re_act.gate`, `re_act.tool_call`, `re_act.breaker_trip`
  tool-level).
- No VCR re-recording needed beyond the new eval cassettes — Phase 3/4 cassettes are
  unaffected since `output_schema` is opt-in per agent and none of the existing demo
  agents declare one (a schema-declaring demo agent is new fixture work, added in §3's spec).

## 8. Out of Scope (deferred, see memory note)

| Item | Reason |
|---|---|
| Pipelines (§7.5) | No consumer yet — design against the real `assistant_agent` use case when it exists |
| Host-app generator for `AgentRunJob` | Job already lives in the domain for this app; a generator serves a different host, not this one, today |
| Concrete `Notifier`/`Broadcast`/`Alerting` classes (§8.1) | Illustrative host stand-ins; instrumentation (§4) is the host-agnostic version that ships instead |
