# ReactAgent — ReAct-Style Assistant Loop (Exploratory Feature)

Status: **experimental, currently live** (July 2026). `ChatChannel#ask` now
dispatches to `ReactChatJob` → `Assistant::ReactAgent` in place of
`ChatAskJob` → `Assistant::Orchestrator` (see `app/domains/assistant/
ARCHITECTURE.md`, which still describes the Orchestrator pipeline this
replaces at the channel level). Also reachable directly via
`Assistant::ReactAgent.new(chat:).call(message:)` in dev/console/specs.

- Implementation: `app/domains/assistant/services/react_agent.rb` (core loop
  only — see code map below) plus its `react_agent/` and
  `concerns/react_agent/` subdirectories.
- Runtime entry points: `Assistant::ChatChannel#ask` (production, via
  `ReactChatJob`), `config/console_chat.rb`'s `react_ask` helper (console).
- Test harness: `spec/domains/assistant/react_agent_flows_spec.rb`
- Cassettes: `spec/cassettes/features/assistant/react_*.yml`

This document records both the design AND the exploratory research that
produced it — the model comparisons, observed failure modes, and the
rationale for each deterministic guardrail.

## Code map

`react_agent.rb` was refactored to hold only the driving loop (`call` /
`react_loop` / `drive` / `act` / `think`) and the shared reply envelope —
everything else was extracted, same `include`-a-concern pattern as
`Assistant::Orchestrator` + `concerns/orchestrator/*` (confirmed via
`config/application.rb`'s `Rails.autoloaders.main.collapse` — `services/
concerns/<agent>/*.rb` → `Assistant::<Agent>::<Concern>`, and any other
`services/<agent>/*.rb` subdirectory nests the same way for non-concern
files). The sections below (§2-§12) describe *behavior*, which this
refactor didn't change — this map is just where each behavior now lives:

| file | behavior | doc section |
|---|---|---|
| `react_agent/step_turn.rb` | `StepTurn` — a PORO that parses itself from raw data (`.from`, `.parse_action_input`) | §2.3 |
| `react_agent/step_schema.rb` | `StepSchema` (structured-output shape) | §2.3 |
| `react_agent/step_agent.rb` | `StepAgent < RubyLLM::Agent` — pure configuration (model, schema, instructions); no custom methods | §2.2 |
| `react_agent/prompt.rb` | the system prompt text | §6 |
| `concerns/react_agent/disambiguation_guard.rb` | the "which one?" guard | §5 |
| `concerns/react_agent/confirmation.rb` | the write-confirmation gate (+ delegate confirmation bubbling) | §4, §11.4 |
| `react_agent/delegates/base.rb` | `Delegates::Base` — the self-contained delegate contract | §11.1 |
| `react_agent/delegates/desk.rb` | `Delegates::Desk` — `ask_desk`, the shipped self-contained delegate | §11.2 |
| `concerns/react_agent/delegation.rb` | `DELEGATES` registry routing, recursive agent delegates | §11 |
| `booking_agent.rb`, `booking_agent/*.rb` | `BookingAgent` — the first live recursive agent delegate (`ask_booking`) | §11.2a |
| `concerns/react_agent/step_chat.rb` | StepAgent child-chat lifecycle | §2.2, §9.1 |
| `concerns/react_agent/interrupt.rb` | cross-request abort signal + transaction wrapper (root-scoped through delegates) | §13, §11.5 |

`StepTurn`/`StepSchema`/`StepAgent`/`Prompt` are nested under `ReactAgent`
(own file, not a top-level sibling like `DispatchAgent`/`DeskAgent`) since
`StepAgent` is exclusively ReactAgent's own reasoning engine, not shared —
nesting preserves `Assistant::ReactAgent::StepAgent` exactly as specs
already reference it. `Prompt` living in its own file is the one deliberate
deviation from `DispatchAgent`/`DeskAgent`'s inline `instructions do
<<~PROMPT...end` convention — a tradeoff for keeping the 160-line prompt
out of the loop-logic file.

**`#think` lives on `ReactAgent`, not `StepAgent` — verified, not assumed.**
An earlier pass moved `think`/parsing onto `StepAgent` as instance methods.
That broke at runtime: `StepAgent.find`/`.create_agent!` (via `BaseAgent`,
which itself just calls `RubyLLM::Agent.create!`/`.find`) return the
underlying `Assistant::Chat` record, never a `StepAgent`-typed object —
confirmed live (`step_chat.class` is `Assistant::Chat`,
`.is_a?(Assistant::ReactAgent::StepAgent)` is `false`,
`.respond_to?(:think)` is `false`). RubyLLM::Agent subclasses are
class-level configuration holders only (model/instructions/schema/tools);
the object you actually call `.ask` on is always the plain Chat record. So
`think` stays a private instance method on `ReactAgent` (`react_agent.rb`),
calling `step_chat.ask(prompt)` — safe because `#ask` is a real delegated
method on the Chat record itself, unlike a *custom* method that would only
exist on the never-instantiated `StepAgent` class. Parsing the raw reply
into a `StepTurn` (or `nil`) is `StepTurn`'s own job (`StepTurn.from`), not
`think`'s — `StepAgent` itself ends up with nothing beyond RubyLLM::Agent
configuration DSL calls, which is why it has no dedicated spec file (fully
exercised by the end-to-end flows already).

One Zeitwerk gotcha worth remembering if this pattern is extended further:
autoloading is one-constant-per-file — `step_turn.rb` and `step_schema.rb`
are separate files (not one file defining both `StepTurn` and `StepSchema`)
because Zeitwerk only auto-registers the constant matching the filename;
referencing the other one first raised `NameError` in practice before the
split. Also note the concern files use fully-nested `module Assistant;
class ReactAgent; module Confirmation` declarations rather than
Orchestrator's compact `module Orchestrator::Actor` style — verified with a
live repro that compact form silently breaks bare constant references to
anything defined directly on the parent class (a real, currently-dormant
bug in `Orchestrator::Actor`'s own `rescue AbortError`, not touched here).

---

## 1. Why a ReAct agent

The v3 pipeline (see `architecture_v3.md`) splits a turn across four LLM
roles: classifier → DispatchAgent (requirements + confirmation protocol) →
ActorAgent (execution) → narration. ReactAgent is an experiment in
collapsing that into a single reasoning loop:

```
loop do
  step = think          # LLM emits Thought + (Action | Final Answer)
  break step.answer if step.final?
  observation = act(step)   # WE run the named tool
  # observation becomes the next user message
end
```

Key inversion vs. the other agents: `OrchestratorAgent` / `ActorAgent` /
`DispatchAgent` hand tools to RubyLLM and let the gem drive the tool-call
loop. ReactAgent gives the LLM **no tools at all** — the LLM only *names*
an action via structured output; the Ruby loop executes it and feeds the
result back. That is what makes the deterministic interceptors (§4, §5)
possible: every proposed write passes through our code before anything
runs.

### 1.1 Why not just let RubyLLM's automatic tool-calling drive this too?

Two reasons — one mechanical, one strategic.

**Mechanical: the guards being enforced aren't single-call decisions, they're
cross-turn or cross-step state, which an automatic tool-calling loop has no
seam for.** RubyLLM's own loop operates *within* one `ask` round-trip: the
model decides, the tool runs, done. That's the right shape when a guard can
be expressed as "validate this argument before running" — which is exactly
what `Tools::Base#call` already does for the cashier guard, entirely inside
the tool class, no loop involvement needed. But ReactAgent's two guardrails
aren't that shape:

- **Confirm gate (§4)** — "pause the entire turn, ask the human, and only
  execute on a *later*, separate message, using a deterministic yes/no parse
  (`ConfirmGate.affirmative?`)." A tool's `#call` runs synchronously to
  completion once invoked; it cannot suspend a conversation and resume next
  turn. That has to be owned by whatever drives the conversation across
  turns — the loop itself.
- **Disambiguation guard (§5)** — "look at the *previous* step's
  `find_customer` observation, and use it to decide whether *this* step
  should even run." That's reasoning over a sequence of steps, not a
  property of the current call in isolation.

Neither guard can be pushed down into "tool middleware" — they're inherently
loop-level concerns, so the loop had to become something Ruby owns.

**Strategic: this is an experiment in moving trust away from the model, all
the way down to the cheapest one available.** The v3 pipeline already
solves turn-spanning confirmation — but by *splitting roles*: `DispatchAgent`
decides for itself, via its own structured-output `status` field, whether a
request needs confirmation. That judgment is still fundamentally an LLM call
trusting the LLM to self-report correctly. ReactAgent tests a different bet:
what if "does this need confirmation" and "is this ambiguous" aren't LLM
judgments at all — not even structured-output judgments — but pure Ruby
predicates (`gated?`, `needs_disambiguation?`) checked against tool metadata
and prior observations?

That bet paid off empirically, not just in theory — §7.2-§7.4 records
`mistral-small` reliably *following* a rule like "name the right action" but
*failing* prompt-only versions of "stop and confirm before writing" or "stop
and ask if the match is ambiguous" (self-confirming writes, silently reusing
fuzzy matches). Once those two decisions moved into code, the small model
passed the full test matrix — which is exactly what this document's closing
line means: *"every failure that mattered was fixed by moving a decision
from the model into code — which is also what made the cheapest model
viable."*

So the manual loop isn't a rejection of RubyLLM's automatic tool-calling in
general — `DeskAgent` uses it happily (§11), because reads have nothing
worth gating. It's there because ReactAgent is deliberately testing whether
collapsing v3's four LLM roles (classifier + dispatch + actor + narration)
down into *one* cheap model becomes safe once you take the two decisions
that used to require careful prompting/specialized stages and make them
deterministic instead. The manual loop is the mechanism that experiment
needs, not a default architectural choice.

### 1.2 Verified against the gem source (`ruby_llm` 1.14.1)

§1.1's claim — "a tool's `#call` runs synchronously to completion once
invoked; it cannot suspend a conversation and resume next turn" — was a
design-time judgment. This subsection is the source-verified version, from
reading `~/.rvm/gems/ruby-3.3.7@care_connect/gems/ruby_llm-1.14.1/lib/ruby_llm/`
directly (`agent.rb`, `chat.rb`, `context.rb`,
`active_record/chat_methods.rb`), in case the question "could we get
ReactAgent's guarantees by adding hooks instead of a manual loop" comes up
again.

**The tool-call decision is 100% native, not text-parsed.** `Chat#complete`
sends `tools:` to the provider as real JSON-schema function definitions and
reads back a structured `tool_calls` array
(`providers/openai/tools.rb#parse_tool_calls`) — there is zero text parsing
of any Thought/Action protocol anywhere in the gem. `response.tool_call?` is
just "is that array non-empty." This is the opposite design point from
`StepAgent`, which has no tools attached at all and instead asks the model
to name an `action` field inside `StepSchema`'s structured JSON, parsed by
`StepTurn.from` and dispatched by hand in `ReactAgent#act`.

**The observation is the bare tool result, not an instruction.** `Chat
#handle_tool_calls` does:
```ruby
result  = execute_tool tool_call
content = content_like?(result) ? result : result.to_s
add_message role: :tool, content:, tool_call_id: tool_call.id
```
No "Observation:" framing, no "continue from this" instruction — the
`role: :tool` message type and `tool_call_id:` linkage are what tell the
model this is a tool result, not the user talking. `ReactAgent
#observation_prompt` has to manufacture that same signal in plain text
(`"Observation: #{observation.to_json}\nContinue from this
observation..."`) sent as an ordinary `role: :user` message, because
`StepAgent` has no native tool-result channel to carry it.

**Real per-step hooks exist, with two concrete limits.** `on_tool_call`
(fires immediately before `execute_tool`) and `on_tool_result` (fires
immediately after) genuinely fire mid-recursion, not just once per whole
turn. But: (1) at the raw `Chat` level each is single-slot
(`@on[:tool_call] = block` overwrites — a second registration silently
drops the first); the AR-persisted `ChatMethods#on_new_message`/
`#on_end_message` wrap-and-chain multiple registrations, but
`#on_tool_call`/`#on_tool_result` at that layer just delegate straight
through (`to_llm.on_tool_call(...)`), so they stay single-slot even there.
(2) the callback's return value is discarded — `@on[:tool_call]&.call(...)`
— so a hook can observe/log/count but not veto or redirect a call. It CAN
raise, and nothing rescues that inside `handle_tool_calls`/`complete`, so an
exception unwinds the whole recursive tree — a legitimate way to build a
hard iteration cap purely with existing hooks. Grepped the gem for
`MAX_`/`max_step`/`max_iteration`/`max_turn`: zero hits — there is no
built-in cap at all; an unbounded model can recurse indefinitely (bounded
only by the Ruby stack, provider cost/latency, or a hook like this).

**`Tool::Halt` and `tool_choice: :none` are the only built-in early-exit
levers**, and neither is a pause/resume mechanism: `Halt` ends the turn
immediately with custom content, skipping the LLM entirely (closer to
`FailureBreaker`'s deterministic fallback than its "one more LLM call to
narrate" step); `tool_choice: :none` (via `with_tools(choice: :none)`)
forces the next response to be text-only, still asking the model, just
without letting it call anything — closer to `break_repeated_failure`'s
narration call (§9.2).

**Delegation needs zero gem changes at all.** A `Tool#execute` calling
another `Agent#ask`/`Chat#ask` synchronously already works today — the
inner agent's own `complete` recursion runs to completion before
`execute_tool` returns, and the outer loop just sees an ordinary (if
slower) tool result. A depth limit is just a counter threaded through your
own constructors, the same shape as `Delegation`'s `depth:`/`root_chat:`
(§11.3) — this is the standard "sub-agent as tool" pattern the gem already
supports, no different from what `Delegates::Base` already does.

**No hook can substitute for the deterministic confirm gate (§4), and this
is structural, not a gap that could be closed with more callbacks.** Grepped
the whole gem for `resume|suspend|pending_confirm|interrupt`: zero hits.
`Chat#complete` → `handle_tool_calls` → `execute_tool` → recurse into
`complete` is one single synchronous Ruby call stack from "model decided to
call a write tool" to "tool executes" — there is no point in that stack
where control returns to the outer Rails request so a human can answer on a
*separate later request* and have the *same pending tool call* resume
without re-consulting the model. The only way to stop mid-loop is `Halt` —
but resuming after that means a brand-new `ask`, where the model decides
**again** whether to call the tool, reintroducing exactly the LLM-decided
non-determinism `ConfirmGate`/`Confirmation` (§4) exist to avoid. Getting
real parity would mean: `Tool#execute` persists the pending
`tool_call.name`/`.arguments` itself and halts with the question; the next
incoming message is checked for that pending state *before* `chat.ask` is
even called, and if affirmative, the real tool runs directly in Ruby
—bypassing the model — with its result fed in as a `role: :tool` message
before letting `complete` continue. That isn't "adding a hook," it's
rebuilding the same outer state machine `Confirmation`
(`resolve_pending`/`restore_step`/`resume_approved`) already is, with a
native tool-call as the action representation instead of a JSON `action`
field.

Also confirmed: neither `RubyLLM.chat` nor `Context#chat` accept a custom
`Chat` subclass — both hard-code `Chat.new(...)`
(`lib/ruby_llm.rb:50`/`context.rb:13`) — and the AR-persisted path
(`ChatMethods#to_llm`) always builds a vanilla `RubyLLM::Chat` too. The only
injection point in the whole gem is passing a pre-built object as `chat:`
directly to `RubyLLM::Agent.new` (bypassing the factory) — not available
through the `acts_as_chat` AR path this app actually uses.

| Capability | Buildable on native tool-calling via existing hooks? |
|---|---|
| Per-step observation (log every action) | Yes — `on_tool_call`/`on_tool_result`, already there |
| Hard iteration cap | Yes — raise inside a hook once a counter trips |
| Delegation + depth limit | Yes — already works today, zero gem changes |
| Repeated-failure breaker | Mostly — `Halt`/`tool_choice: :none`, minus the "one more LLM call to narrate" nuance |
| Deterministic mid-loop write confirmation with exact-step resume | **No** — needs an app-owned pause/resume state machine; structurally the same conclusion as §1.1, now verified at the mechanism level |

### 1.3 Comparison against the ReAct paper ([arXiv:2210.03629](https://arxiv.org/abs/2210.03629))

`ReactAgent` implements the paper's **core loop principle** faithfully —
augment the action space with a language "thought" that reasons but doesn't
touch the environment, interleave it with a real action, feed the resulting
observation back into context, repeat until a terminal action. It is **not**
a word-for-word reproduction of the paper's actual *method*. Five concrete
divergences:

1. **Elicitation technique.** The paper elicits the behavior via **few-shot
   in-context exemplars** — the prompt bakes in several fully worked
   `Thought i: / Action i: / Observation i:` trajectories, run against a
   non-fine-tuned base LLM (PaLM-540B, some GPT-3 runs). `react_agent/
   prompt.rb` contains **zero worked examples** — it's pure zero-shot
   instruction ("reason about what to do, act with ONE tool, observe the
   result, repeat") against an instruction-tuned model
   (`mistral-small-latest`). Same idea stated in prose, not demonstrated —
   a materially different way of getting the behavior, chosen because
   modern instruction-tuned models don't need worked exemplars the way the
   paper's base models did.
2. **Output format.** The paper's Thought/Action/Observation lines are free
   text, parsed by string matching. `StepSchema` forces every turn through
   JSON-schema-constrained structured output with an `enum` on `action` —
   the model cannot emit a malformed or off-menu action. The paper's method
   has no equivalent hard constraint.
3. **Cadence.** The paper doesn't force strict 1:1 Thought/Action pairing —
   e.g. its WebShop trajectories use sparse thoughts to save context
   budget, and a thought is explicitly defined as an action that consumes
   no environment turn. `StepSchema` requires a non-optional `thought`
   string on every single turn, always paired with exactly one action —
   stricter than the paper's own usage.
4. **Scope.** The paper's action spaces are small and read/simulation-only
   (`search`/`lookup`/`finish` for HotpotQA/FEVER; navigate/take/put for
   ALFWorld; click/search for WebShop) — no write-safety, confirmation,
   disambiguation, or sub-agent delegation concept exists in it, because
   none of its benchmark environments needed one. `Confirmation` (§4),
   `DisambiguationGuard` (§5), `FailureBreaker` (§9.2), and the delegate/
   recursion system (§11) are this app's own additions for a live,
   write-capable production assistant, entirely outside the paper's scope.
5. **One genuine echo.** The paper proposes switching to CoT
   self-consistency (sample several reasoning paths, majority-vote) when
   ReAct repeats the same action/observation for several consecutive
   steps, to escape a stuck loop. `FailureBreaker`
   (`REPEAT_FAILURE_LIMIT = 2`) detects the same trigger — a repeated
   identical action+input — but the remedy differs: not resampling/voting,
   a deterministic forced-finish that narrates the failure to the human and
   stops retrying. Same failure mode noticed independently, different fix.

**Verdict:** same principle, not the same method — a from-scratch
reimplementation of ReAct's *shape* using tooling (schema-constrained
structured output) the 2022 paper didn't have, aimed at a domain (safe
production writes) the paper never addressed.

**How `RubyLLM::Agent`'s native tool-calling fares against the same paper.**
It fully embodies the "Act" half and the observation-feedback recursion —
the `role: :tool` message → recurse into `complete` mechanism (§1.2) is
functionally the same context-update as the paper's `o_t → c_{t+1}`. Where
it falls short of the paper's actual thesis: the paper's central empirical
claim is that **forced, explicit verbalized reasoning before acting**
measurably beats an "Act-only" baseline (their own ablation) on grounding,
interpretability, and error recovery. Native tool-calling doesn't force
that. `RubyLLM::Message` does carry a separate `content` field alongside
`tool_calls`, plus a distinct `thinking` field/`tokens.thinking`
(`message.rb`), and `Chat#with_thinking(effort:, budget:)`
(`chat.rb:81-86`) can request a provider's native extended-thinking trace —
so a model *can* verbalize reasoning next to a tool call. But both are
**optional and model/provider-dependent**: nothing in the gem requires
either, and a model is free to go straight from a user message to
`tool_calls` with empty `content`.

So out of the box, `RubyLLM::Agent`'s native loop sits architecturally
closer to the paper's **"Act" baseline** than to "ReAct" — the paper found
Act-only weaker specifically on interpretability and recovering from bad
observations. It only becomes genuinely ReAct-equivalent if you opt into
`with_thinking` for a reasoning-capable model (or the model narrates in
`content` unprompted) — and even then, the paper's Thought text is designed
to be visible, in-context reasoning that becomes verbatim part of the next
turn's prompt, whereas provider "thinking" tokens are often a separate,
sometimes-redacted internal channel rather than plain context the way
`StepSchema`'s `thought` field is.

---

## 2. Architecture

### 2.1 The loop (`ReactAgent < ApplicationBase`)

```mermaid
flowchart TD
    Start(["call(message)"]) --> AddUser["add_message(user, message)"]
    AddUser --> Reset{"ConfirmGate.reset?"}
    Reset -- yes --> CancelPending["cancel_pending!\n(clear session, close step chat, force_abort!)"]
    CancelPending --> AbortMsg["add_message(assistant, envelope(:abort))"]
    AbortMsg --> CloseChat(["chat.status_closed!\n(cascades: closes all children)"])

    Reset -- no --> Housekeeping["consume_disambig_flag!\nsession_start?(message)"]
    Housekeeping --> MaybeReset["maybe_reset_step_chat!(message)"]

    subgraph MRSC["§9.1 continuation check (skipped while pending_confirmation? / just-consumed disambig flag)"]
        direction TB
        BareData{"bare_data_reply?\n(phone/email — no lexical\ncontent for any model)"}
        BareData -- yes --> KeepOpen1["keep step chat open"]
        BareData -- no --> RespondsTo{"continues_pending_reply?\n(response_to? cross-encoder)"}
        RespondsTo -- yes --> KeepOpen2["keep step chat open"]
        RespondsTo -- no --> TopicShift{"topic_shift?\n(bi-encoder)"}
        TopicShift -- yes --> CloseStale["close_step_chat!"]
        TopicShift -- no --> KeepOpen3["keep step chat open"]
    end

    MaybeReset --> MRSC
    MRSC --> PendingConf{"pending_confirmation?"}

    PendingConf -- yes --> ResolvePending["resolve_pending(message)\n(§4 — negative: abort envelope;\naffirmative: resume_approved → drive;\nneither: fresh react_loop)"]
    PendingConf -- no --> ReactLoop["react_loop(message) = drive('Request: …')"]

    ResolvePending --> AddAssistant
    ReactLoop --> AddAssistant["add_message(assistant, answer)"]
    AddAssistant --> TurnEnd(["turn complete"])

    Start -.rescue AbortError.-> Silent(["silent — no message added\n(superseded by a newer turn)"])
    Start -.rescue StandardError.-> GeneralFail["failure envelope + chat.status_error!\n+ close_step_chat!"]

    subgraph DRIVE["drive(prompt) — capped at MAX_ITERATIONS = 8"]
        direction TB
        Think["think(prompt)\n(step_chat.ask → StepTurn.from)"] --> ParseOK{"step nil?"}
        ParseOK -- yes --> ParseFail(["envelope(:failure, PARSE_FAILURE_REPLY)"])
        ParseOK -- no --> IsFinal{"step.final?"}
        IsFinal -- yes --> Finalize(["finalize → envelope(:done, …)\n+ ask_desk options/charts if any"])
        IsFinal -- no --> Disambig{"needs_disambiguation?"}
        Disambig -- yes --> DisambigMenu(["forced_disambiguation\nenvelope(:confirmation, options)"])
        Disambig -- no --> Gated{"gated?\n(untrusted write)"}
        Gated -- yes --> ConfirmAsk(["request_confirmation\nenvelope(:confirmation, yes/no)"])
        Gated -- no --> AbortCheck{"force_abort?"}
        AbortCheck -- yes --> RaiseAbort(["raise_abort!\n→ propagates to call's rescue"])
        AbortCheck -- no --> Act["act(step)"]

        Act --> IsAskDesk{"action == ask_desk?"}
        IsAskDesk -- yes --> AskDesk["ask_desk: DeskAgent.resolve_for(chat).ask(query)\n+ DeskAgent.attach_charts!"]
        IsAskDesk -- no --> RunTool["transaction(requires_new: true) do\n  tool_class.new.call(action_input)\n  raise_abort! if force_abort?\nend"]

        AskDesk --> NextIter["prompt = observation_prompt(observation)"]
        RunTool --> NextIter
        NextIter --> Think

        NextIter -.8 iterations exhausted.-> CapClose(["close_step_chat!\nenvelope(:failure, ITERATION_CAP_REPLY)"])
    end

    ReactLoop -.calls.-> Think
```

- `option :chat` — the parent (staff-facing) `Assistant::Chat`.
- `call(message:)` appends the user message to the parent chat, runs the
  pipeline, appends the final answer as the parent's assistant message.
- `drive(prompt)` — the actual loop, capped at `MAX_ITERATIONS = 8`.
  Exit paths, in order of check per iteration:
  1. unparseable step → `PARSE_FAILURE_REPLY`
  2. `final_answer` → the answer text
  3. disambiguation guard fires → deterministic "which one?" menu (§5)
  4. confirm gate fires → deterministic confirmation question (§4)
  5. otherwise: execute tool, feed `Observation: {json}` back
  6. cap exhausted → `ITERATION_CAP_REPLY`

### 2.2 StepAgent — the persisted reasoning trail

`ReactAgent::StepAgent < RubyLLM::Agent` (`include BaseAgent`,
`chat_model Chat`, `temperature 0.2`, `schema StepSchema`). It is created
as a **child chat of the parent** via
`StepAgent.create_agent!(parent: chat)` — same pattern as
`DispatchAgent` in the orchestrator's `Dispatch` concern.

Consequences:

- Every `Request:` prompt, every structured Thought/Action step, and
  every `Observation:` is a persisted `Assistant::Message` row on the
  child chat. **The conversation history IS the ReAct scratchpad** — an
  earlier iteration of this class threaded an in-memory scratchpad
  through the prompt; that was deleted when StepAgent landed.
- `pending_step_chat` reuses the open child across turns, which gives
  the loop conversational memory for free ("find Bob" … "update **his**
  phone" resolves without a second lookup).
- Chat compaction (`Chat::COMPACT_THRESHOLD = 100`) bounds the history
  the LLM replays.

### 2.3 Structured output (`StepSchema`)

One `RubyLLM::Schema` with four **required** string fields — Mistral's
json_schema mode rejects optional properties, so "" is the sentinel for
not-applicable:

| field | meaning |
|---|---|
| `thought` | free-text reasoning |
| `action` | enum: all `ToolRegistry::TOOL_CLASSES` keys + `final_answer` |
| `action_input` | tool args as a JSON-object **string** (decoded by `parse_action_input`) |
| `answer` | staff-facing reply; only meaningful when `action == final_answer` |

The `action` enum is derived from the registry, so adding a tool to
`ToolRegistry::TOOL_CLASSES` automatically exposes it here (`TOOLBOX`
aliases that constant since the "all tools" expansion; the POC started
with only the customer CRUD trio).

### 2.4 Tool execution (`act`)

`tool_class.new.call(step.action_input)` — going through
`Tools::Base#call` keeps the cashier guard (`{error: :no_cashier}`) and
arg sanitization; `RubyLLM::Tool#call` (1.14.1) normalizes/validates the
keyword args. Unknown actions and raised errors become error
observations (`{error: :unknown_action | :tool_failure}`) rather than
exceptions, so the LLM can react to them.

---

## 3. Session state on the parent chat

ReactAgent stores its cross-turn state in the parent's `ai_session`
JSONB, coexisting with `SessionStore` semantics:

| key | meaning | lifetime |
|---|---|---|
| `awaiting: "react_confirm"` | a write step is paused for confirmation; `react.step` holds the serialized step | one turn — the next message resolves it |
| `react_disambig: true` | the guard just emitted a disambiguation menu | one turn — consumed (deleted) at the start of the next `call` |

`SessionStore.pending?` sees `awaiting`, so the surrounding
infrastructure's notion of "pending action" holds.

---

## 4. Confirm gate (deterministic write confirmation)

**Rule:** before acting on a tool where `write? && !trusted?`, the loop
pauses. This mirrors the `ToolRegistry` taxonomy — trusted writes
(`create_customer`, `queue_customer`, `start_queued_session`,
`add_item_to_order`, `transfer_customer`) are "auto"; untrusted writes
(`update_customer`, `finish_session`, `cancel_queued_customer`,
`mark_provider_*`) require staff confirmation.

Flow:

1. `request_confirmation(step)` persists the proposed step to
   `ai_session` and returns a confirmation question **composed in Ruby**
   from the step's args ("Please confirm — update customer
   (customer_code: CABC1, phone: …). Proceed? (yes/no)"). The LLM writes
   none of it.
2. The next turn goes through `resolve_pending`, which clears the session
   first (one-turn-sticky, same as the orchestrator) and branches on
   `ConfirmGate` — regex + embedding centroids, **never** the LLM:
   - `negative?` → `NEGATIVE_REPLY`, nothing runs.
   - `affirmative?` → `resume_approved`: re-hydrate the step, execute it,
     feed the observation back into `drive` so the LLM narrates (or
     continues a multi-step request).
   - neither → the staff moved on; the pending step is dropped and the
     message runs as a fresh request.

Known limitation (shared with the dispatch lane): "yes but make it X
instead" resolves as a bare affirmative only if ConfirmGate matches it;
amendments to the pending step are not parsed.

The prompt explicitly forbids the LLM from asking for confirmation
itself, and tells it that a `Request:` arriving after a proposal with no
`Observation` means the action was cancelled.

## 5. Disambiguation guard (deterministic fuzzy-match interception)

**Why it exists:** prompt rules alone were not enough for small models
(§7.3). `find_customer` is a fuzzy search — a match may be a different
person sharing a first name — and `create_customer` does not de-dupe by
name.

Mechanics (`remember_find_matches` / `needs_disambiguation?` /
`forced_disambiguation` / `consume_disambig_flag!`):

- During the loop, the matches from the latest `find_customer`
  observation are snapshotted.
- A proposed step in `GUARDED_CUSTOMER_WRITES`
  (`create_customer, queue_customer, start_queued_session`) is
  intercepted when matches exist:
  - `create_customer`: blocked on **any** match (duplicate risk);
  - `queue_customer` / `start_queued_session`: blocked on **multiple**
    matches, or even a **single** match when the request looks like a
    session start (`SESSION_START_REQUEST = /\b(walk[ -]?in|start)\b/i`)
    — mirroring DispatchAgent's "ask even for one match" session rule.
- The menu is built in Ruby from actual match data (name — code — phone
  or email, "(walk-in)" tag per patronage, capped at
  `DISAMBIG_MATCH_LIMIT = 5`, plus "None of these — add as a new
  walk-in").
- A one-turn `react_disambig` flag lets the staff's pick through on the
  next turn without re-interception; the turn after that, the guard is
  armed again.

Trade-off accepted: queue-only requests with a single match proceed
without asking (matches DispatchAgent's queue-only rule); the
session-start regex is a POC heuristic that could later be replaced by
the classifier.

---

## 6. Prompt design

`ReactAgent.system_prompt` (class method, interpolated into StepAgent's
`instructions` block; persisted on child creation, applied as runtime
instructions on `find`). Sections:

1. **Output contract** — one step per turn, the four schema fields.
2. **Tools** — generated by `tool_descriptions` from each tool class's
   `description` + `parameters` DSL, so the prompt cannot drift from the
   tool definitions.
3. **Worked examples** — closes the gap §1.3 flags: `ReactAgent` shipped
   with **zero** few-shot exemplars, pure zero-shot instruction. Two
   sources, joined under one `## Worked examples` header (positioned
   after `#{delegate_descriptions}`, before `## Code identification`):
   five generic exemplars centralized in `Prompt.build` covering
   cross-cutting reasoning patterns that don't belong to any one tool or
   delegate (write-confirmation cadence, O-vs-C code-prefix
   disambiguation, stop-and-ask on an ambiguous match, don't retry on
   error, multi-step chain continuation without re-asking staff); plus
   each delegate's own worked example via `Prompt.delegate_elicitations`,
   sourced from an optional `Delegates::Base#elicitation` accessor
   (`ELICITATION` constant) — same derivation pattern as
   `#description`/`DESCRIPTION`, but nil-safe since not every delegate
   needs one. Because `Prompt.build` resends on every `think()` call (up
   to `MAX_ITERATIONS` times per request), the addition was offset by
   trimming prose the exemplars make redundant: the standalone
   `CRITICAL — O codes vs C codes` paragraph (the O-vs-C exemplar now
   carries that lesson), the two confirmation-cadence `## Rules` bullets
   (collapsed into one line), and the error-retry and `ask_desk`-boundary
   `## Rules` bullets (each shortened to a `(see worked example)`
   pointer). Full rationale and the one-time before/after VCR quality
   comparison:
   `docs/superpowers/specs/2026-07-04-react-agent-elicitation-design.md`.
4. **Code identification** — ported **verbatim** from DispatchAgent
   (`dispatch_agent.rb` "## Code identification"): `#`-prefix stripping,
   entity-by-prefix table (C/P/O/I/Q/SVC-/PRD-/SKU-), ORD- receipt-number
   vs O-code warning, "a code is authoritative — skip the name lookup".
   ⚠️ If DispatchAgent's section changes, update this copy too.
5. **Asking the staff** — ReactAgent has no options/buttons schema;
   questions go out as a `final_answer` with a numbered list.
6. **Session start rules 1–7** — adapted from DispatchAgent: grammar
   rule ("customer first, PROVIDER follows 'with', service after 'for'"),
   the customer-lookup branch with the HARD create rule (create only on
   `no_matches`, name exactly as written — never invent surnames or
   contact info), providers are never created, exact service codes,
   already-queued check, busy-provider menu, and the
   queue→start chain ("queue_customer does NOT accept service_codes").
7. **Other flows** — queue-only, cancel (list_queue for the
   session_code first), transfer, finish-by-Q-code (skip both lookups),
   add-item O-code rules, attendance reason enum.
8. **Presenting customers** — patronage-aware match display.
9. **Rules** — one action per step; never self-confirm; dangling
   proposal = cancelled; resolve codes before writing; error-observation
   handling (adjust once or finish); `no_cashier` → tell staff to check
   in at the register; reports are read-only; ≤3-sentence outcomes-first
   final answers; deletion/payments/refunds/exports are out of scope.

Deliberately NOT ported from DispatchAgent: the pending/confirmation/
auto/done status protocol and the options JSON (the gate and guard do
this deterministically), markdown menu formatting, ActorAgent prompt
building.

---

## 7. Model research: mistral-large vs mistral-small

All findings from live dev-tenant runs (`bin/rails runner`, throwaway
records cleaned up afterwards), plus the recorded spec cassettes.

### 7.1 Baseline (customer CRUD only, pre-hardening)

mistral-small passed: phone lookup, gated update yes/no, out-of-scope
refusal, duplicate-phone create refusal, compound create. Verdict at
that stage: fine for single-entity lanes.

### 7.2 Full tool surface, walk-in flow — where raw small failed

"walk-in John with **Bob** for haircut" (Bob Santos is a provider):

- **small**: searched *customers* for both names, **created Bob as a
  customer**, hallucinated surnames ("John Doe", "Bob Smith") into
  ungated trusted writes, queued both, hit the iteration cap.
  Reproduced twice (before and after seed replant — the second run
  had no environmental excuse).
- **large**: resolved Bob → provider `PL283` via `find_provider`
  immediately, created "John" verbatim.

Confound found and eliminated along the way: a stale dev-seed queue
entry made `queue_customer` with a provider code fail with
`Invalid range … overlaps previous range` for BOTH models (the error
escaped the tool's `rescue ActiveRecord::RecordInvalid` — different
exception class; still an open observation, §9). `db:seed:replant`
cleared it.

### 7.3 Fix 1 — prompt hardening

Adding the grammar rule ("the person after 'with' is the PROVIDER —
never search customers for that name, NEVER create them as a customer")
plus the DispatchAgent code-identification/session/flow sections fixed
small's role confusion and name hallucination: 2/2 clean passes on the
previously failing phrasing, correct `no_cashier` endings.

What prompt hardening did NOT fix: the disambiguation stop. With a
single fuzzy match ("walk-in Elton …", Elton Durgan existing), small
silently reused the match; large stopped and asked. Pattern: small
follows mechanical rules but blows through rules that require
interrupting its own momentum.

### 7.4 Fix 2 — the deterministic guard

The disambiguation guard (§5) moved that stop out of the model. After
it landed, small passed the full matrix: guard menu on turn 1 (zero
writes), pick "1" continues with the existing customer, no-match names
created verbatim.

### 7.5 Decision

`MODEL = "mistral-small-latest"` is now the default (switched July 2026
after the harness passed 3/3 on first-take small recordings; the full
harness was then re-recorded on small — 12/12 first take, cleaner than
the original large recording, which needed identity-check detour
adaptations).

Residual risk, explicitly untested: phrasing variance (Taglish, typos,
unusual word order). Cassettes freeze one conversation; they prove the
flows CAN work on small and catch code/prompt regressions, not live
variance. A periodic `RERECORD_CASSETTES=1` run — or a live eval batch
over varied phrasings — is the check before relying on it harder.

Recording-time behavioral notes (kept for future re-records):

- mistral-large asks its own identity-check question on bare-name
  writes ("Is this the correct John Smith to update?"). The update
  specs use the authoritative `#C-code` form to skip it.
- The queue-only spec tolerates an optional verify-then-confirm shape
  (`call_agent("yes, that's him") unless already queued`).

---

## 8. Test harness

`spec/domains/assistant/react_agent_flows_spec.rb` — 12 examples,
mirroring `orchestrator_flows_spec.rb` conventions: `:mistral` tag,
per-example cassettes matched on `%i[method uri]` (bodies vary between
runs), and `and_wrap_original` hashid/code remap stubs so codes the LLM
echoes from record time resolve to THIS run's records on replay.

**Six VCR flows** (recorded once, live; replay deterministic):

| cassette | flow |
|---|---|
| `react_walk_in_auto_create` | no-match walk-in → create (anchored verbatim-name assert) → queue → start; customer/event/order counts |
| `react_walk_in_disambiguation` | existing John → turn 1 asks with zero writes → pick "1" starts for the existing record |
| `react_update_confirm_yes` | `#C-code` update → gate pause (`SessionStore.pending?`) → "yes" → phone changed |
| `react_update_confirm_no` | gate pause → "no" (no LLM call) → `NEGATIVE_REPLY`, no mutation |
| `react_lookup_phone` | read lane answers with the real phone |
| `react_queue_only` | trusted write queues without a gate pause |

**Six deterministic examples** (no VCR; only `Assistant::Chat#ask` is
stubbed — the tools execute for real): bare "no" against a staged
pending step; guard intercepting `create_customer` (asserts menu text,
phone display, `react_disambig` flag, zero creates); the flag letting
the next turn through; parse failure; iteration cap.

Re-record: `RERECORD_CASSETTES=1 bundle exec rspec
spec/domains/assistant/react_agent_flows_spec.rb` (or tag one example
`vcr: { tag: :rerecord }`).

---

## 9. Known gaps / open questions

1. ~~**StepAgent child chats are never closed by ReactAgent.**~~ **Fixed.**
   `close_step_chat!` now closes the open StepAgent child at the same
   points the orchestrator closes DispatchAgent children: iteration cap
   (`drive`), a negative confirmation (`resolve_pending`'s "no" branch),
   and any unhandled error (`call`'s rescue). A fourth path,
   `maybe_reset_step_chat!`, ports the orchestrator's "topic shift" close
   reason via `DiscourseContinuity.topic_shift?(previous_user_message,
   message)` (bi-encoder, no LLM call) — the trail resets lazily on the
   next message once the subject actually changes, rather than eagerly
   on every successful `final_answer`. That preserves the §2.2
   conversational-memory behavior ("find Bob" … "update his phone") for
   genuine follow-ups while still bounding growth for unrelated
   requests. The topic-shift check is skipped while a confirmation is
   pending or right after a disambiguation menu, since those replies
   ("yes"/"no"/"1") aren't topic judgments — same carve-out
   `ConfirmGate`/`ResponseGate` use elsewhere. Covered by the "Step chat
   lifecycle" examples in `react_agent_flows_spec.rb`.

   **Follow-up fix (two rounds — first round was insufficient, verified
   live before shipping the second):** `topic_shift?` alone (a bi-encoder)
   misclassifies short, context-free follow-up answers as unrelated topic
   shifts — verified live: `topic_shift?("add customer henry bane",
   "09461398888")` returns `true`, because a bare phone number has no
   lexical/semantic overlap with the request it's actually answering.
   Reported as a real bug: staff add a customer, the assistant asks a
   follow-up question, staff reply with just the missing detail (a phone
   number, an email, a bare code) — the step chat was being wrongly
   closed, wiping all memory of who the answer was even for.

   *Round 1* ported Orchestrator's own two-tier check (`resolve_category`'s
   `continuation?` before `topic_shifted?`): `maybe_reset_step_chat!` calls
   `#continues_pending_reply?` (wraps `DiscourseContinuity.response_to?`, a
   cross-encoder reranker) *before* `topic_shift?`. This is necessary and
   still in place — it correctly handles bounded prompts (confirm-gate
   yes/no, disambiguation menus, via the assistant's own `options` from its
   last envelope, same extraction `Message#options` already does for the
   frontend) and open-ended text follow-ups that share some vocabulary with
   the pending question.

   *But round 1 alone was NOT sufficient* — verified live before
   considering this closed: `response_to?("with phone number 09471298998",
   prior_user_message: "add customer william empaces")` also returns
   `false`. Raw reranker scores showed why: the prior message ranks
   *correctly* above the "unrelated" sentinel (`0.0553` vs `0.0318`) but the
   gap (`0.0235`) falls just under `ResponseGate::MARGIN` (`0.03`) — a
   near-miss, not a categorical failure. Adding a `frame_anchor` didn't
   close the gap either. This exact case is in
   `docs/assistant/answer_vs_shift_investigation.md`'s own original
   hard-case table (§1: *"What is the customer phone number? / 0917 555
   1234 / response"*) — flagged as hard from the start, and never
   re-validated against the investigation's later, validated recipe (§8b,
   "16/16 with dual anchor + catalog pre-gate + pronoun resolution"), which
   solved a *different* hard-case class (anaphora, new-item continuations)
   and moved on without circling back to this one.

   *Round 2*, per that investigation's own conclusion (§8a: *"cross-
   encoders score relevance; continuation is governed by coreference +
   frame structure + pragmatics — none of which is relevance... the fix
   must change what the model compares"* — and its recommended mitigation
   for referentially-dependent replies, *"ellipsis = continuation cue...
   cheap regex, no coref needed"*): `#bare_data_reply?` is a deterministic
   pre-gate checked *before* `#continues_pending_reply?` — a phone number
   (7+ digits once non-digits are stripped) or an email address, anywhere
   in the message, short-circuits straight to "don't reset," without asking
   either model. A bare data value has no lexical content for any encoder
   to rank in the first place, so don't ask one. Biasing toward
   "continuation" is the safe failure direction here — worst case the
   trail carries a little extra unrelated history; the other direction
   silently loses all context for who the reply was even for. Both
   `response_to?` and `topic_shift?` are still consulted for everything
   `bare_data_reply?` doesn't match (genuine topic shifts, closed-set
   confirms, ordinary text follow-ups).

   Regression tests: "keeps the step chat open on a bare phone-number
   follow-up without consulting either model" (reproduces the exact
   reported scenario end-to-end) and a dedicated `#bare_data_reply?`
   examples group, both in `react_agent_flows_spec.rb`.
2. ~~**No repeated-failure breaker.**~~ **Fixed.** `FailureBreaker`
   (`concerns/react_agent/failure_breaker.rb`) tracks failure signatures
   (`[action, action_input]`, exact equality) across the loop's iterations;
   once the same signature has failed `REPEAT_FAILURE_LIMIT` (2) times, the
   loop stops retrying and force-finalizes with one last LLM call that
   narrates the error — falling back to a deterministic
   `envelope(:failure, "I couldn't complete <action> — <detail>.")` (and
   closing the step chat, matching the iteration-cap exit) when that call
   doesn't come back as a final answer. Tracking is loop-local instance
   state; nothing is written to `ai_session`. Covered by the
   "Repeated-failure breaker" examples in `react_agent_flows_spec.rb`.
3. ~~**`queue_customer` error contract.**~~ **Fixed.** The overlap error
   is `WorkingHours::InvalidConfiguration` (from the `working_hours` gem,
   raised during queue-position/schedule math) — NOT
   `ActiveRecord::RecordInvalid`, which is why it escaped the tool's
   rescue. The tool now rescues it into
   `{error: :scheduling_conflict, message:}`, normalizes the
   `RecordInvalid` rescue to `{error: :invalid, message:}` (the raw
   validation message used to BE the error key, unmatchable by any
   consumer), and `Orchestrator::FastPath::ERROR_MESSAGES` humanizes
   `scheduling_conflict`. No blanket rescue in the tool — everything else
   remains `act`'s responsibility.
4. **`SESSION_START_REQUEST` is a regex heuristic.** Could reuse the
   category classifier instead.
5. **Not integrated with the Orchestrator.** No classifier, no
   fast-path, no topic-shift/discourse machinery, no reset handling
   (`ConfirmGate.reset?` is only honored by the orchestrator). If
   ReactAgent graduates, it either replaces the dispatch lane behind the
   classifier or becomes an alternative pipeline — undecided.
6. **Confirmation amendments** ("yes but …") are not parsed — same
   limitation as the dispatch lane.
7. **Duplicated prompt text**: the code-identification section is a
   copy of DispatchAgent's. If both agents live on, extract a shared
   constant (like `MarkdownAlerts::INSTRUCTIONS`).

---

## 10. Comparison with the v3 dispatch pipeline

| aspect | v3 (Dispatch/Actor) | ReactAgent |
|---|---|---|
| LLM roles per turn | classifier + dispatch + actor (+ desk) | one StepAgent (+ nothing) |
| tool loop driver | RubyLLM gem, inside the agent | Ruby `drive` loop, outside the LLM |
| write confirmation | LLM emits status "confirmation"; ConfirmGate validates the reply | gate intercepts in code; LLM never asks |
| disambiguation | prompt rule + LLM-composed options JSON | deterministic guard + Ruby-composed menu |
| tool whitelist | per-category + gate-filtered for Actor | full registry; safety via gate/guard instead |
| child chat lifecycle | closed on done/shift/cap/cancel | closed on shift/cap/cancel/error; "done" relies on the next shift check (§9.1) |
| model | mistral-large (dispatch) + mistral-small (actor/classifier) | mistral-small only |
| reply shape | `{status, message, options?, charts?}` envelope (18 call sites, 2 bare-string exceptions) | same envelope, including `charts` (§11/§12) |

---

## 11. Delegation (the `DELEGATES` registry)

ReactAgent's `TOOLBOX` is the full `ToolRegistry::TOOL_CLASSES` (21 tools,
including `analyze`), so the root agent already has the same raw tool
*access* as `Assistant::DeskAgent`. Rather than growing the root's own prompt
and toolbox to cover every specialism (platform-FAQ answering, analytics
composition, and — going forward — any other narrowly-scoped assistant),
delegation treats a specialist as a callable sub-agent action, the standard
ReAct "sub-agent as tool" pattern: the outer loop never sees the delegate's
internal reasoning, it runs synchronously to a finished reply that comes
back as one `Observation:`, same as any other tool.

`ReactAgent::DELEGATES` is the registry — action name → delegate class:

```ruby
DELEGATES = {ask_desk: Delegates::Desk}.freeze
```

Adding a delegate is one class plus one registry entry. Each entry is one of
**two kinds**, both entered through the same `delegate?`/`delegate` dispatch
in `concerns/react_agent/delegation.rb`:

- **`Delegates::Base` subclasses** — self-contained (e.g. `Desk`). One
  `#call` runs the delegate's own internal loop/logic and returns a finished
  reply. They bypass the confirm gate entirely, so they **must not write**.
- **`ReactAgent` subclasses** — recursive agent delegates, entered via
  `#delegate_call` instead of `#call`, with their own toolbox/prompt/model
  and full confirm-gate support (§11.3-§11.4 below).

`delegate?(step)` checks `self.class.delegates.key?(step.action.to_sym)`;
`delegate(step)` branches on `klass <= ReactAgent` to route to the right
kind. `action_input` for a delegate action is always free text —
`{"query": "..."}` — never tool args.

### 11.1 `Delegates::Base` contract

```ruby
class Base
  def self.description = self::DESCRIPTION

  def initialize(chat:) = ...
  def call(action_input) = raise NotImplementedError
end
```

- `DESCRIPTION` — a frozen heredoc constant on the subclass; becomes the
  `### <name>` prompt section via `Prompt.delegate_descriptions` (derived
  from the registry, same pattern as `Prompt.tool_descriptions` for tools —
  the prompt stays in sync with the registry automatically). Must include an
  "Arguments:" line.
- `#call(action_input)` — returns a Hash with `:message` and `:status`
  (+ optional `:error`, read by `FailureBreaker#record_step_failure` so
  repeated identical delegate failures still trip the breaker, §9.2). Any
  other key in the returned Hash is opaque passback data — surfaced
  untouched on the turn's final envelope (see §12) rather than cluttering
  the reasoning trail.
  `Delegation#remember_delegate_extras` is the one place that trims a
  `Base` delegate's reply down to `{message:, status:, error:}.compact` for
  the Observation while merging every other key onto `@delegate_extras` (blank values filtered via `Hash#compact_blank`, matching the old per-key `.present?` guard it replaced).

Delegates of this kind run OUTSIDE `act`'s write transaction — they drive
their own LLM calls and must never hold a DB savepoint open across one.

### 11.2 The `Desk` delegate (self-contained example)

`Delegates::Desk < Delegates::Base` covers the two things the root agent has
no equivalent for: **`:meta` platform-FAQ answering** (`PlatformKnowledge
::CONTENT` is baked into Desk's and DispatchAgent's prompts, but never the
root ReactAgent's) and **analytics/report composition quality** (Desk runs
mistral-large with a dedicated report prompt).

- `#call` calls `DeskAgent.resolve_for(chat).ask(query)` — the same
  create-or-reuse-child/1h-idle-recycle lifecycle Orchestrator's desk lane
  uses, extracted onto `DeskAgent` itself (`DeskAgent.resolve_for`) so both
  callers share one implementation. `Orchestrator::Desk#resolve_desk_chat`
  is a one-line delegate to it.
- The desk child chat is independent of the `StepAgent` child chat — the
  `close_step_chat!` triggers (§9.1) only ever touch `agent: StepAgent.name`
  children, so no interaction there. Desk's own chat follows its existing
  1h-idle lifecycle regardless of who calls `resolve_for`.
- No confirm-gate or disambiguation-guard interaction: `gated?` and
  `needs_disambiguation?` both key off `TOOLBOX[step.action.to_sym]` /
  `GUARDED_CUSTOMER_WRITES.include?(step.action)`, and `"ask_desk"` matches
  neither, so it flows straight through as a plain read.
- **Chart rendering is wired up via `DeskAgent.attach_charts!`.** Turning
  Desk's `analyze` tool calls into rendered `charts` (`ChartDeriver` +
  `ChartBuilder`) used to be private to `Orchestrator::Desk#attach_charts!`;
  it's now `DeskAgent.attach_charts!`/`.recent_analyze_calls` (same
  extraction move as `resolve_for`) — `Orchestrator::Desk#attach_charts!` is
  a one-line delegate to it. `Delegates::Desk#call` captures
  `baseline = desk.messages.maximum(:id).to_i` before calling `desk.ask`,
  then calls `DeskAgent.attach_charts!(reply, desk:, since_id:)` after.

Tested in `react_agent_flows_spec.rb`'s "ask_desk delegation" examples
(deterministic, no VCR) and `react_agent/delegates_spec.rb`'s "DELEGATES
registry"/"Delegates::Base contract" examples; `desk_agent_spec.rb` covers
`DeskAgent.resolve_for`/`.attach_charts!`'s lifecycle in isolation.
`react_agent_flows_spec.rb`'s "Analytics via ask_desk end-to-end" describe
block (live VCR) proves the real small `StepAgent` model chooses `ask_desk`
on its own for open-ended/multi-metric requests. One recording caveat: the
report examples need `Current.cashier` set up — without it, Desk's own
"Report concerns" flag a missing cashier session, changing the answer's
wording enough to break substring assertions like `/queue/i`.

### 11.2a `BookingAgent` (the first live recursive agent delegate)

`Assistant::BookingAgent < Assistant::ReactAgent` — registered as
`ask_booking` — schedules, lists, cancels, and reschedules a customer's
future appointment (`Calendar::Event`, `status: :tentative`, distinct from
same-day walk-in queue's `status: :upcoming`). It's the first live
**recursive** delegate (§11.3): a full nested ReAct loop, not a
self-contained one like Desk.

- Its own 5-tool toolbox lives under `Assistant::BookingAgent::Tools::*`
  (`app/domains/assistant/services/booking_agent/tools/*.rb`) — kept out of
  the shared `Assistant::Tools::*`/`ToolRegistry` namespace, since that
  registry also feeds Orchestrator's category classifier and mixing booking
  in would be unrelated scope creep. `book_appointment` is trusted
  (additive/reversible, like `queue_customer`); `cancel_booking` and
  `reschedule_booking` are gated (bubble a confirm-gate ask to staff exactly
  as §11.4 describes).
- `DELEGATES = {}` on `BookingAgent` itself — a leaf specialist, it never
  recurses further.
- Its own `StepSchema`/`StepAgent`/`Prompt` are separate files, not shared
  with the root's: a subclass cannot reuse `ReactAgent::StepSchema` (its
  `enum:` is hardcoded to the root's own action list) or the root's
  `Prompt.build` (root-specific worked examples/rules), though
  `BookingAgent::Prompt.build` does reuse `ReactAgent::Prompt
  .tool_descriptions` for its own tool list.

**A real Zeitwerk circularity, and the general fix.** The obvious
registration — a bare `ask_booking: BookingAgent` entry in the root's
`DELEGATES` hash — creates a genuine circular autoload: `class BookingAgent
< ReactAgent` needs `ReactAgent` already resolved, but the bare
`BookingAgent` reference inside `react_agent.rb`'s own class body needs
`BookingAgent` already resolved. Whichever file loads first — a spec
referencing `Assistant::BookingAgent` directly, or Zeitwerk's eager-load
traversal order in CI/production (`booking_agent.rb` sorts alphabetically
before `react_agent.rb`) — raises `NameError` resolving the other
mid-`require` (Ruby's require guard won't re-enter a file that's already
loading, so the constant it would have defined never appears in time),
reproduced as a full Rails boot failure under `CI=true`. The fix: every
`DELEGATES` value
is a **class-name string**, constantized lazily by the `.delegates` class
method — never a bare class reference evaluated at file-load time:

```ruby
DELEGATES = {
  ask_desk: "Assistant::ReactAgent::Delegates::Desk",
  ask_booking: "Assistant::BookingAgent"
}.freeze

def delegates
  DELEGATES.transform_values { |value| value.is_a?(String) ? value.constantize : value }.freeze
end
```

This is the general fix, not a one-off special case for `BookingAgent` —
any future recursive delegate is one string entry, same as Desk's
self-contained one, restoring "adding an agent = one class + one entry"
without special-casing each new recursive delegate's resolution.
`Prompt.delegate_descriptions`/`delegate_elicitations` default to
`ReactAgent.delegates` (the resolved method) rather than the bare
`DELEGATES` constant, since the constant alone no longer carries resolved
classes.

Tested in `spec/domains/assistant/booking_agent_spec.rb` (the agent's own
ReAct loop, deterministic, real DB records via `Calendar::Event.book!`) and
`react_agent/delegates_spec.rb`'s "DELEGATES registry" section (registry
string-storage + `.delegates` constantization). Verified load-order
independence directly (ran `booking_agent_spec.rb` before and after
`delegates_spec.rb` in the same process, and under `CI=true` eager-load) —
not just assumed safe from reading the code.

### 11.3 Recursive agent delegates

A `ReactAgent` subclass can be registered as a delegate directly — a fully
independent ReAct loop with its own tools, prompt, and model, nested inside
the parent's. The subclass configuration surface (`react_agent.rb`) is what
makes this possible without forking the loop logic:

```ruby
class << self
  def toolbox     = TOOLBOX      # override: this delegate's own tool set
  def delegates   = DELEGATES    # override: usually {} — see MAX_DEPTH below
  def step_agent  = StepAgent    # override: the subclass's own StepAgent,
                                  # carrying its own instructions/model/schema
  def description = self::DESCRIPTION
end
```

Root defaults (`TOOLBOX`, `DELEGATES`, `StepAgent`) mean a plain
`ReactAgent.new` is unaffected — only a subclass that overrides these
becomes a scoped specialist. `actions` (and therefore what `StepSchema`
accepts) is derived from the subclass's own `toolbox`/`delegates`, not the
root's.

**The delegate container chat.** Nesting is chat-nesting, mirroring
`StepAgent`'s own child-chat pattern one level up: `root chat → delegate
chat → delegate's own StepAgent step chat`. `Delegation#delegate_chat_for`
resolves-or-creates, keyed by the delegate class name — one open container
chat per delegate class per parent, reused across turns for continuity
("who is Bob?" … "and his email?" stays on the same `FakeSpecialist` child).
The container chat never `#ask`s anything itself — it only holds the
parent↔delegate dialogue history and the delegate's `ai_session` — but it
still needs `assume_model_exists`/`model`/`provider` set explicitly at
creation, because RubyLLM's `before_save` callback resolves a *default*
model on any chat that doesn't have one (a real catalog/network lookup
unless told otherwise), even though this chat's model is never actually
used.

**`#delegate_call(message)`** is the nested entry point (parallel to the
root's `#call`): same turn skeleton minus the root-only concerns (reset
handling), and the reply comes back to the caller as a parsed Hash instead
of a JSON string. `Delegation#delegate_to_agent` calls it via
`delegate_agent(klass).delegate_call(delegate_query(step))`, where
`delegate_agent` instantiates the subclass with `depth: depth + 1,
root_chat: root_chat` — `root_chat` threads all the way down unchanged, see
§11.5.

A finished delegate reply (string-keyed, parsed JSON) is trimmed for the
Observation the same way a `Base` delegate's is:
`Delegation#remember_agent_extras` pulls `message`/`status`/`error` into a
**symbol-keyed** `{message:, status:, error:}.compact` — symbol-keyed
deliberately, matching every other Observation shape, because
`FailureBreaker#record_step_failure` checks `observation.key?(:error)` and a
string-keyed hash would silently defeat the breaker for repeated failing
delegate calls (§9.2/§11.6). A confirmation-status reply is the one
exception: it's returned to the caller *raw* (string-keyed), skipping
`remember_agent_extras`, so `drive`'s bubble check
(`delegate_confirmation?`, which reads `reply["status"]`) can recognize it
before it would otherwise be squashed — see §11.4.

**`MAX_DEPTH = 2`.** The root runs at depth 0, its delegates at depth 1,
theirs at depth 2. `delegate_to_agent` refuses to go deeper: at
`depth >= MAX_DEPTH` it returns `{error: :max_depth_reached, message:
"Delegation limit reached — answer with your own tools."}` without creating
a container chat or calling `delegate_call` at all, so a depth-limited
delegate must answer using its own tools. In practice this only bites when
a delegate subclass's own `delegates` registers itself or another
recursive delegate — the shipped `Desk` entry is a `Base` delegate with no
further nesting, so the default configuration never reaches depth 2 through
`ask_desk` alone.

### 11.4 Confirmation bubbling

A recursive agent delegate has its own confirm gate (§4) — its toolbox may
contain untrusted writes just like the root's. When the delegate's `drive`
gates a step, that confirmation must reach staff (the delegate has no
channel of its own to ask through) without the parent losing track of which
delegate is waiting for an answer:

- The delegate's own gate (`request_confirmation`) persists as normal — on
  **its own chat's** `ai_session`, exactly like a root-level pending
  confirmation (`{"awaiting" => "react_confirm", "react" => {"step" =>
  step.to_h}}`).
- `drive`'s loop notices `delegate?(step) && delegate_confirmation?(observation)`
  right after `act(step)` returns, and calls
  `bubble_delegate_confirmation(step.action, observation)`: the **parent**
  persists `{"awaiting" => "react_confirm", "react" => {"delegate" =>
  step.action.to_s}}` on its own chat — WHICH delegate is awaiting an
  answer, not the step itself (the step lives on the delegate's own chat) —
  and returns the delegate's confirmation envelope as the turn's reply.
  Staff sees exactly ONE yes/no ask, even though two chats (parent +
  delegate) are each independently gate-pending.
- **Routing the answer down** — `Confirmation#resolve_delegate_pending`,
  reached from the parent's `resolve_pending` when `pending["delegate"]` is
  present:
  - delegate gate-pending + yes/no → forward the message via
    `agent.delegate_call(message)`; the delegate's own `resolve_pending`
    executes (yes) or cancels (no) and continues its loop. Its finished
    reply feeds back into the parent's loop as the Observation via
    `drive(observation_prompt(remember_agent_extras(reply)))`.
  - delegate gate-pending + neither yes nor no → staff moved on mid-chain:
    `close_delegate_chats!` (closes every open agent-delegate container,
    cascading to their step chats) and re-enter as a fresh request
    (`react_loop(message)`) — mirrors the non-delegate branch in
    `resolve_pending` one level up.
  - delegate **not** gate-pending → the delegate bubbled a non-gate
    confirmation instead (e.g. its own disambiguation guard's menu, §5, run
    inside the delegate). Whatever staff replied — a menu pick, free text,
    anything — is forwarded as a plain continuation via `delegate_call`; if
    the delegate bubbles again (a real gate ask this time), it re-persists
    the same way.
- **Neither branch drops the chain on a normal yes/no round-trip** — only
  the "staff moved on" case above closes the delegate containers.
- The whole exchange is generic across delegate types: `resolve_delegate_pending`
  looks up the delegate purely by name (`self.class.delegates.fetch(name.to_sym)`),
  so it works the same for any recursive agent delegate, not just one
  hardcoded pairing.

### 11.5 Abort is root-scoped

A recursive delegate's own writes go through the exact same `act`/`transaction`
wrapping as the root's (§13) — but the abort *signal* they check is scoped to
the **root** chat, not the delegate's own: `Interrupt#abort_cache_key` reads
`root_chat.to_gid(abort: :react_agent)`, and `root_chat` is threaded
unchanged from the top of the tree down through every `delegate_agent` call
(`root_chat: root_chat`, never `root_chat: chat`). This means a single
`force_abort!` call against the root chat is enough to interrupt a write
happening anywhere in the tree — staff cancelling/superseding the top-level
turn kills in-flight work at any depth, not just the root's own tool calls.
`raise_abort!` still raises `AbortError` the normal way inside the
delegate's own `act` transaction, rolling back only that delegate's write;
the exception then propagates up through `delegate_call` (no local rescue)
to the parent's own `act`/`call`, where the *root's* `rescue AbortError`
finally swallows it silently — an abort anywhere in the tree stops the
whole tree, cleanly, with a single root-scoped cache key. See §13 for the
full mechanism this reuses.

---

## 12. Reply envelope parity with Orchestrator

Every `Assistant::Orchestrator` reply (desk/dispatch/actor/fast-path lanes
combined — 18 `chat.add_message(role: :assistant, ...)` call sites audited
across `orchestrator.rb` and its concerns) is built around a `{status:,
message:}` envelope, plus `options` (dispatch confirmations, now also
ReactAgent's confirmation/disambiguation turns) and `charts` (desk analytics
— now also ReactAgent's `ask_desk` turns, see §11's `DeskAgent.attach_charts!`
extraction). Only two of those 18 call sites (`:out_of_scope`, the
`MAX_DISPATCH_TURNS` cap) break the envelope and store a bare string instead
— pre-existing Orchestrator inconsistencies, not a pattern ReactAgent copies.

Until this change, ReactAgent replied with a **plain string** in almost every
case — only the `ask_desk`-with-options case and the general-failure rescue
were enveloped. That meant every ReactAgent-driven message rendered as
generic `idle` in the frontend
(`app/frontend/features/Chat/Conversation/AIMessage.jsx`'s `STATUS_CONFIG`
defaults to `idle` when `content?.status` is absent) with no status
icon/color, and its confirmation/disambiguation questions got none of the
autocomplete-suggestion UX (`content?.options`) dispatch confirmations
already have.

`ReactAgent#envelope(status, message, **fields)` is now the single choke
point every terminal return in `react_agent.rb` goes through — a generic
keyword splat rather than named `options:`/`charts:` params, so any
delegate can surface a new envelope field without changing `envelope`'s
signature (see §11.1's `Delegation#remember_delegate_extras`/
`#remember_agent_extras` and `@delegate_extras`):

| ReactAgent situation | envelope | notes |
|---|---|---|
| successful `final_answer` | `{status: "done", message:}` (+ any opaque passback data a delegate call accumulated on `@delegate_extras` — `options`/`charts` today via `ask_desk`) | `finalize` |
| iteration cap exhausted | `{status: "failure", message: ITERATION_CAP_REPLY}` | deliberately does NOT copy Orchestrator's bare-string cap wart — treated as the same *kind* of "couldn't complete" outcome as parse failure |
| unparseable step | `{status: "failure", message: PARSE_FAILURE_REPLY}` | matches dispatch's parse-failure shape |
| disambiguation guard fires | `{status: "confirmation", message: <numbered menu>, options: [{label, value}, ...]}` | `options` built from `@find_matches` via the existing `match_label` helper, one per match plus "None of these" — same data, now also structured |
| confirm gate fires | `{status: "confirmation", message: <question>, options: [{label:"Yes",value:"yes"},{label:"No",value:"no"}]}` | matches DeskAgent's own prompt rule: "For ANY confirmation turn ending in 'Confirm? (yes/no)', you MUST include options" |
| negative confirmation | `{status: "abort", message: NEGATIVE_REPLY}` | matches Orchestrator's negative/reset `:abort` shape |
| unhandled error (`call`'s rescue) | `{status: "failure", message:, error:}` | unchanged from before this section — already matched Orchestrator's *top-level* failure shape; deliberately does NOT add the `parsed:` struct-leak Actor's own failure path has |

No new `status` values were invented — every one above is a value the
frontend's `STATUS_CONFIG` already recognizes, confirmed by reading
`AIMessage.jsx` directly rather than assuming. `SessionStore.pending?`/
`ai_session` are unaffected — that's a separate JSONB column, not the
message `content` this section is about.

---

## 13. Interrupt (abort mid-turn)

`Assistant::Orchestrator` has a race-condition safety mechanism — see
`app/domains/assistant/ARCHITECTURE.md`'s "Abort mechanism" section: if
staff send a cancel/negative message while a prior turn for the same chat
is still writing (e.g. two overlapping `ChatAskJob` runs), the newer turn
writes a cache-based abort signal; the older, now-stale turn checks that
signal right after its write and, if superseded, raises `AbortError`
*inside* the transaction wrapping that write — rolling it back — and the
exception is rescued silently (no assistant message emitted).

`concerns/react_agent/interrupt.rb` ports the same primitive for
ReactAgent, scoped precisely to where it actually performs writes: `act`
(one tool call per ReAct step), not the whole `drive` loop.

- `force_abort!`/`force_abort?`/`clear_abort!`/`raise_abort!` mirror
  Orchestrator's own methods exactly, with a **distinct cache-key scope**
  (`chat.to_gid(abort: :react_agent)` vs. Orchestrator's `abort:
  :orchestrator`) so the two signals never collide for the same chat.
  `option :run_at` is captured once at construction — `force_abort?` is true
  once an abort has been written *after* that.
- `drive` checks `force_abort?` at the top of each loop iteration, right
  before calling `act` — a cheap early-out that stops the loop from even
  attempting another tool call once superseded, no transaction needed there
  (nothing has been written yet this iteration to roll back). This is in
  *addition* to the check inside `act` below, not a replacement for it —
  the loop can still be mid-write when an abort signal lands.
- `act` wraps the tool invocation itself:
  ```ruby
  transaction(requires_new: true) do
    result = tool_class.new.call(step.action_input)
    raise_abort! if force_abort?
    result
  end
  rescue AbortError
    raise
  rescue => e
    ...
  ```
  Checking *after* the call (not before) mirrors `run_actor`'s own
  placement — the write already happened; the check decides whether to
  keep it or roll it back. The `rescue AbortError; raise` guard is load-
  bearing, not decorative: `act`'s existing generic `rescue => e` would
  otherwise swallow `AbortError` into an ordinary `{error: :tool_failure}`
  observation fed back to the LLM, and the loop would keep reasoning —
  exactly the opposite of what an abort should do.
- **`requires_new: true` is required, not optional decoration.** A nested
  `ActiveRecord::Base.transaction do...end` without it just *joins* whatever
  transaction is already open rather than creating a real SAVEPOINT — in
  production that's harmless (nothing else wraps `act`), but under RSpec's
  `DatabaseCleaner`-wrapped transactional tests it means a raised exception
  wouldn't roll back until the *test's own* transaction unwinds at
  teardown, making the write incorrectly appear to persist for the rest of
  that example. Confirmed by hitting exactly this failure while writing the
  spec, before adding `requires_new: true`.
- `call` gets a `rescue AbortError` clause **before** the generic
  `rescue => e` (Ruby matches rescue clauses in order) — silent, matching
  Orchestrator's documented contract exactly: no assistant message is
  emitted for a stale, aborted turn. No `Sentry.capture_exception` either;
  an abort is an expected, intentional signal, not an error worth alerting
  on.
- **The rescue does NOT force-close the step chat.** An earlier version of
  this called `close_step_chat!` here, mirroring `run_actor`'s own abort
  rescue (which does close `chat_dispatch`). That's deliberately not ported:
  ReactAgent already has `StepChat#maybe_reset_step_chat!` (§9.1), which
  decides whether to reset the reasoning trail based on topic shift at the
  start of the *next* turn. Forcing a close on every abort would needlessly
  throw away continuity ("find Bob" … "update his phone") for an abort that
  turns out to be same-topic follow-up traffic; letting the existing
  topic-shift check make that call — same as it already does for every
  other turn — is simpler and more consistent than adding a second,
  abort-specific closing rule.

**What's deliberately not included:**
- **No trigger wired up yet.** Orchestrator only ever calls `force_abort!`
  from one place (`cancel_pending!`, itself triggered by a reset/negative
  message while a dispatch is open). Nothing in ReactAgent calls
  `force_abort!` today — the mechanism exists as a capability, ready for a
  call-site (the natural mirror would be `confirmation.rb#resolve_pending`'s
  `ConfirmGate.negative?` branch) if/when ReactAgent actually runs via an
  overlappable async job rather than synchronously.
- **No `interrupt_on_updated_instructions!` equivalent** — Orchestrator's
  *second*, separate signal (comparing a dispatch child chat's newest
  message timestamp against `run_at`). Different question (same-request
  "did a newer message arrive on this specific child chat" vs. cross-request
  "did someone else mark this chat aborted").

**Testing note:** `config/environments/test.rb` sets `config.cache_store =
:null_store`, so `Rails.cache` is a no-op in tests — `force_abort!`/
`force_abort?` can't round-trip through it there. This is exactly why
Orchestrator's own existing test
(`orchestrator_flows_spec.rb` "force_abort! on bare 'no'") only asserts that
`force_abort!` gets *called*, never that `force_abort?` subsequently returns
true. `react_agent_flows_spec.rb`'s "Interrupt (abort mid-turn)" examples
follow the same convention for the integration-level behavior (stub the
outcome directly); `spec/domains/assistant/react_agent/interrupt_spec.rb`
covers the cache mechanics themselves in isolation, swapping in a real
`ActiveSupport::Cache::MemoryStore` for that one spec via an `around` hook.

---

## 14. Reset (bare "reset" command)

Mirrors `Orchestrator#call`'s own reset handling — `ConfirmGate.reset?` is a
plain, deterministic string check (`message.to_s.strip == 'reset'`, no
regex/embedding, no `Embedder::Error` risk), matched **first**, before
`consume_disambig_flag!`/`maybe_reset_step_chat!`/anything else in `call`:

```ruby
if ConfirmGate.reset?(message)
  cancel_pending!
  chat.add_message(role: :assistant, content: envelope(:abort, "Reset Chat #{chat.id}, closed."))
  return chat.status_closed!
end
```

`cancel_pending!` mirrors `Orchestrator#cancel_pending!` almost line for
line — `SessionStore.clear(chat)`, `close_step_chat!` (Orchestrator's own
version calls `close_dispatch!` here), then `force_abort!` (§13) so a
still-running turn for this chat gets interrupted too, not just the one
handling the reset.

`close_step_chat!` inside `cancel_pending!` is mostly redundant with
`chat.status_closed!`'s own `after_commit :close_children_chats` cascade
(§9.1's `Chat` model callback closes every open child, including the step
chat, whenever the parent transitions to `status_closed`) — kept anyway for
parity with Orchestrator's structure, and in case `cancel_pending!` is ever
called from a path that doesn't end in `chat.status_closed!` (Orchestrator's
own `cancel_pending!` is called from exactly such a path too — the
negative-while-dispatch-open branch, which cancels the pending write
without closing the whole chat; ReactAgent's confirm gate (§4) already
handles its own negative-confirmation case separately and doesn't currently
route through `cancel_pending!` — that's a possible future consolidation,
not done here).

The through-line of the whole exploration: **every failure that
mattered was fixed by moving a decision from the model into code** —
which is also what made the cheapest model viable.
