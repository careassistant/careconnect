# ReAct Thought Editing & Trajectory Correction — Design

**Date:** 2026-07-19
**Status:** Draft
**Related:** `docs/re_act/re_act_core_engine_specification.md` (the as-built engine spec this
extends — §6.7 projection, §8 suspension/resume), `app/domains/re_act/ARCHITECTURE.md`,
the ReAct paper's Appendix A.3 (Yao et al. 2022, "Human-in-the-loop behavior correction
on AlfWorld" — the mechanic this ports), `docs/superpowers/specs/2026-07-06-re-act-assistant-agents-design.md`
(§4 centralized-elicitation rationale this deliberately does not disturb).

## 1. Problem

Two related gaps, one shared mechanism:

**Human thought editing.** The ReAct paper's only human-in-the-loop mechanic — a human
inspects the reasoning trace mid-task, deletes a hallucinated Thought or adds a hint, and
the model continues conditioned on the edited trace — has no analog in the engine. Today a
staff member facing a parked agent with a visibly wrong plan has exactly two blunt levers:
deny (inject a denial observation and hope the model replans) or `close!` (abandon the
tree). Neither can remove a hallucinated premise from the model's context; a denial only
appends to it.

**Hallucination correction is human-speed or nothing.** The engine's existing responses to
a thrashing run are all terminal: `failure_streak` ≥ 3 aborts (`circuit_open`), a
repeatedly-failing tool gets disabled, `max_steps` kills the run. Live recordings have
already caught the concrete failure class (ARCHITECTURE.md, preflight rationale):
mistral-small inventing codes like `booking_code: "Qabc123"` — the schema example — and
gating on them. Preflight now catches *that* symptom at the confirmable-tool boundary, but
nothing catches an invented code on a non-confirmable tool, and nothing attempts
mid-run correction before the breaker gives up.

Both gaps resolve through the same channel: a way to write into the agent's own reasoning
trace that the model sees but the loop's accounting does not misread.

The engine is unusually well-positioned for this because of two existing properties:

1. The trace is durable, ordinary data — Thoughts are `assistant_messages` rows;
   `Domain::Trajectory` is a projection, never a source of truth.
2. The model re-reads full history every heartbeat — `session.continue` →
   `chat.complete` re-sends all messages via `Chat#order_messages_for_llm`. Edit a row
   and the next heartbeat is conditioned on the edited trace automatically. No prompt
   change is required (the paper needed none either).

## 2. Decision summary

1. **One new message kind, `"thought_edit"`** — the shared channel. Model-visible
   (survives `order_messages_for_llm`), projected as a `Thought` and **never** a
   `FinalAnswer`, regardless of position. Used by human hints, human revisions
   (provenance tag), and machine-injected corrective hints alike.
2. **Three human edit operations** via a new `Application::EditTrace` service, exposed as
   `ReAct.edit_trace`: **revise** (rewrite a Thought's text), **retract** (blank a pure
   Thought), **hint** (append a steering Thought). Thoughts only — Observations and
   Actions are the event log the breaker/budget derive from and are never editable.
3. **Edits only on parked or terminal chats, never `running`.** Mid-run intervention is
   the existing pause flow (`RedisFenceSignal.signal!(root_id, :pause)` → checkpoint ①
   parks → edit → resume with fresh `run_at`). Nothing new to build there.
4. **Automated correction as an escalation ladder, cheapest first:**
   deterministic detectors (zero LLM cost, run every iteration) → optional critic agent
   (one cheap LLM call, trigger-gated) → human (unchanged: breaker aborts, gate parks,
   editing applies to the parked tree). Phase 1 ships detectors only; the critic is
   deferred until measured evidence shows canned hints leave a residual failure class.
5. **Agents append, only humans mutate.** Machine correction is hint-injection only —
   never revise/retract. One hint per trigger per turn; the breaker's authority to abort
   is never overridden.

## 3. The `thought_edit` kind

### 3.1 Why the existing kinds can't carry this

`Message::TAGGED_KINDS` (`confirmation`, `decision`) are excluded from **both**
`Chat#order_messages_for_llm` and `TrajectoryProjection` — host-transcript-only. A
corrective hint needs the *opposite* asymmetry: **included in LLM history, constrained in
the projection**. Specifically, `TrajectoryProjection#assistant_steps` maps the last
relevant assistant message with content to `FinalAnswer` — a hint appended to a parked
chat would be that last message, so on resume `trajectory.finished?` would be instantly
true and the run would complete having done nothing. That is the one genuine trap this
design exists to avoid.

### 3.2 Semantics

| Concern | Behavior |
|---|---|
| Role | `assistant` — the paper's semantics: the editor writes *as* the model's own reasoning |
| `order_messages_for_llm` | **included** (i.e. NOT added to `TAGGED_KINDS`) — new constant `Message::MODEL_VISIBLE_KINDS = %w[thought_edit]` documents the asymmetry |
| `TrajectoryProjection` | always maps to `Steps::Thought`, never `FinalAnswer`, regardless of `last:` |
| Turn scoping | unaffected — assistant rows never move `current_turn_start` (only untagged user rows do) |
| `action_count` / `failure_streak` | unaffected — Thoughts count toward neither |
| Host rendering | renders as a distinguishable "edited/steered" turn (host concern, out of scope here) |

A **user-role hint was considered and rejected twice over**: an untagged user row moves
the turn anchor (`TrajectoryProjection#current_turn_start`), resetting
`action_count`/`failure_streak` mid-run; and semantically it is just a new instruction,
which `ReAct.run(message:)` already provides. The novel capability is specifically
writing into the agent's own head.

### 3.3 Projection change

`TrajectoryProjection#assistant_steps` gains one branch ahead of FinalAnswer detection:

```ruby
def assistant_steps(message, last:)
  return [Domain::Steps::Thought.new(text: message.content.to_s)] if thought_edit?(message)
  # ... existing branches unchanged
end

def thought_edit?(message) = message.kind == "thought_edit"
```

`skip?` is untouched — `thought_edit` must NOT join the skipped kinds (it must both
count toward `last:` correctly-as-a-Thought and reach the model).

## 4. Human editing — `Application::EditTrace`

### 4.1 Service surface

New application service, container-registered, exposed through the facade:

```ruby
ReAct.edit_trace(chat:, op: :revise,  message_id:, content:)   # rewrite a Thought's text
ReAct.edit_trace(chat:, op: :retract, message_id:)             # blank a pure Thought
ReAct.edit_trace(chat:, op: :hint,    content:)                # append a steering Thought
```

Returns the usual `Success()` / `Failure[reason, message]`. `chat` may be **any chat in
the tree** (`chat.root.tree` membership is validated) — the hallucination usually lives
in a specialist's trace, and the parked tree is reachable via the envelope's
`pending_chat_id`/`chain`.

### 4.2 Validation pipeline (ordered, all short-circuit to `Failure`)

1. **Status guard** — the *root*'s status must be in the editable set:
   `awaiting_confirmation`, `awaiting_input`, `blocked`, `paused` (the parked states —
   job dead, tree fully in Postgres). `running` is always refused: an edit racing a
   heartbeat is unwinnable. (`failed` repair-and-rerun is deferred — §8.)
2. **Target guard** (revise/retract) — message exists, belongs to the tree, role
   `assistant`, and for **retract**: carries no `tool_calls` (deleting a row with
   tool_calls orphans its Observation → `:observation_without_action`). Revise IS allowed
   on a row with tool_calls — the Thought text is separate from its Actions.
   Observations (`role: "tool"`) and the pending marker are never valid targets.
3. **Content guard** — non-blank for revise/hint.
4. **Apply** — see below.
5. **Invariant re-check** — re-project the affected chat and refuse (rolling back) if
   `Trajectory#violations` is non-empty after the edit. Cheap insurance that no future
   edit op can corrupt the trace the loop's accounting reads.

### 4.3 Apply mechanics and provenance

The engine already mutates message rows in place (`ApplyDecision#stamp`), so in-place
revision is not foreign — but a human rewriting the model's words deserves an audit
trail:

- **Revise:** `message.update!(content: new_text, kind: "thought_edit")`, with the
  original text preserved (new nullable `content_before_edit` jsonb/text column on
  `assistant_messages`; append-only history of prior values if revised twice). The kind
  stamp doubles as the host UI's "edited by staff" marker and keeps the row
  FinalAnswer-proof forever after.
- **Retract:** *blank, don't delete* — `update!(content: "", kind: "thought_edit")` with
  the original preserved. Row deletion would disturb message ordering/ids and the audit
  trail; a blank Thought projects as no step (existing `return [] if content.blank?`
  branch) and re-sends to the model as an empty turn ruby_llm tolerates — verify in
  Phase 1's spike; if the provider rejects empty assistant content, substitute a neutral
  `"[retracted]"` body.
- **Hint:** `chat.messages.by(:assistant).create!(content: text, kind: "thought_edit")`.

All three record who edited (`account_id` already auto-assigned by
`Message#assign_chat_account` from the chat — sufficient for now since edits arrive
through host controllers acting as `Current.account`).

### 4.4 Interaction with a pending confirmation — pinned explicitly

While `awaiting_confirmation`, the pending `ToolCall` args are **frozen**, and approve
executes them regardless of any thought edit (`ApplyDecision#approve` — the model is
never re-invoked between approval and execution, by design). Editing the thought behind
the pending action therefore changes nothing about what approve does. The honest
semantics, stated for hosts:

- Wrong *plan* → **deny** (optionally with free text), then hint — the denial observation
  plus the hint steer the replan.
- Wrong *reasoning that will outlive this action* → edit/hint freely; it applies to all
  future heartbeats.
- Edit-then-approve is legal but the edit does not alter the approved execution.

## 5. Automated correction — the escalation ladder

### 5.1 Tier 1: deterministic detectors (Phase 2, no LLM cost)

The loop already derives "something is wrong" signals every iteration; today they only
abort. Tier 1 turns the near-miss thresholds into corrective hints through the same
`thought_edit` channel:

| Detector | Trigger (all read the current turn's projection) | Canned hint |
|---|---|---|
| **Groundedness** | a proposed Action's `*_code`/`*_codes` arg values do not appear in any prior Observation content this turn, nor in the goal text | "the code ⟨X⟩ does not appear in any tool result you have seen — do not invent identifiers; look it up first or ask" |
| **Failure-streak pre-trip** | `failure_streak == policy.max_consecutive_failures - 1` | "your last N attempts failed — change approach now; repeating will end the run" |
| **Repeat action** | an Action identical (tool + args) to one that already produced a failed Observation this turn | "you already tried ⟨tool⟩ with these exact arguments and it failed — do not repeat it" |
| **Budget pressure** | `action_count == policy.max_steps - 2` and not finished | "you have 2 actions left — converge on a final answer" |

The groundedness detector is the highest-value item: it targets the observed invented-code
failure class directly, covers non-confirmable tools that preflight never sees, and is a
string-membership check over the projection — zero cost.

**Detection placement — two candidates, decided here for the adapter:** the natural
checkpoint-shaped home is `RunAgent#advance` between ③ and ④, but the loop only sees the
trajectory *between* heartbeats — an Action is proposed and executed *within* one
`session.continue`, so a loop-side groundedness check would always run one observation
too late. The groundedness and repeat-action detectors therefore live in
`RubyLLMToolAdapter#execute` (alongside preflight, before the gate), where the proposed
args are in hand *before* execution — returning a `failure_halt` with the corrective
message, which is precisely the preflight pattern already proven to let the model
self-correct in the same turn. The streak/budget detectors, which need no pending
action, live in `RunAgent#advance` as a hint-injection step just before
`session.continue`.

**Mechanics of a loop-side hint:** append the `thought_edit` row, then let
`session.continue` run — the model's next turn sees the hint as its own latest thought.
One hint per detector per turn (tracked via the projection: a `thought_edit` Thought with
the detector's canned prefix already present ⇒ don't re-inject), so a stubborn model
can't be nagged into an injection loop.

### 5.2 Tier 2: critic agent (deferred — build only on evidence)

A `corrector` container key behind a new `Domain::Ports::Corrector`
(`decision(trajectory:, policy:) → nil | String`), default no-op. When a Tier 1 trigger
fires something a canned hint can't phrase (e.g. a streak of different tools failing for
a shared wrong premise), one call to a cheap model (mistral-small tier) with the
projected trajectory: "identify the flawed assumption; reply with a one-sentence
correction." Output becomes the same `thought_edit` hint.

Constraints pinned now so Tier 2 can't drift when built:

- **Trigger-gated only** — never every step; an unconditional critic doubles latency and
  cost for mostly-fine steps.
- **Hint-only** — the critic never revises/retracts. A small critic confidently rewriting
  the trace is a second hallucination source with editorial power; a wrong hint is just
  one more thought the model can weigh.
- **No critic loops** — one hint per trigger, then the breaker's authority stands. A bad
  critic and a bad agent must not ping-pong until `max_steps` (the ask-loop failure mode
  the ask-budget was built to kill).

Rationale for deferral: self-correction literature is consistent that (a) correction
helps most when the failure signal is external and reliable — the failed observations
qualify, and the deterministic detectors exploit exactly them — and (b) ungrounded LLM
critics add noise as often as signal. Tier 1 likely captures most of the value. Measure
first (§7), build second.

### 5.3 Policy knobs

`Domain::Policy` gains, all defaulted so existing agents are untouched:

```ruby
attribute :grounding_check,   Types::Strict::Bool.default(true)
attribute :corrective_hints,  Types::Strict::Bool.default(true)   # streak/budget/repeat detectors
attribute :critic,            Types::Strict::Bool.default(false)  # Tier 2, off until built
```

## 6. Implementation plan

**Phase 0 — the load-bearing spike (first, before anything else):** a spec proving
ruby_llm's `complete` re-reads message *content* from the DB each call rather than an
in-memory cache — everything above hangs on it. `ActsAsChatSession`'s callback-stacking
workaround shows in-memory chat-object reuse is already a known sharp edge. Assert: edit
a persisted assistant row's content → next `continue` sends the edited text (VCR or a
request-inspection double). Also verify the blank-retracted-row provider behavior
(§4.3).

**Phase 1 — the channel + human editing:**
1. `Message::MODEL_VISIBLE_KINDS`, projection branch (§3.3), `order_messages_for_llm`
   spec coverage: a hint on a parked chat does NOT project as FinalAnswer and DOES reach
   LLM history.
2. Migration: `content_before_edit` on `assistant_messages` (nullable; Assistant rows
   unaffected).
3. `Application::EditTrace` + container key + `ReAct.edit_trace` facade, full validation
   pipeline (§4.2), invariant re-check.
4. Docs: engine spec §6.7/§8 updates, ARCHITECTURE.md section.

**Phase 2 — deterministic correction:**
1. Detector predicates as pure trajectory/args functions in `domain/` (sibling of
   `FailureBreaker` — they are the same kind of object).
2. Adapter-side groundedness + repeat-action checks (preflight-pattern `failure_halt`);
   loop-side streak/budget hint injection with the once-per-turn guard.
3. Policy knobs; `re_act.correction` ActiveSupport::Notifications event
   (`chat_id`, `detector`, `action` ∈ `halt`/`hint`).

**Phase 3 — critic (deferred):** only if Phase 2 measurement (§7) shows a residual
failure class canned hints don't address.

Host UI (trace edit affordances over the existing ephemeral-trace broadcast) is a
separate host-side design, out of scope here.

## 7. Success criteria / measurement

- Phase 0 spike green — else the whole design pivots (fork-and-replay becomes the
  fallback; see §8).
- Phase 1: on a parked cascade (the existing clerk-cascade cassette shape), a hint +
  resume changes the model's next Thought; revise/retract survive the invariant check;
  every refusal path (`running` chat, tool row target, tool_call-bearing retract) is
  spec'd.
- Phase 2: re-run the existing smoke/cassette suite and count `circuit_open` /
  `max_steps` terminal failures prevented (converted to completions or clean asks) vs.
  a control run with `corrective_hints: false`. The invented-code class specifically:
  groundedness must catch the `"Qabc123"`-style fabrication on a *non-confirmable* tool,
  where preflight has no jurisdiction.
- No regression in leaf cassettes that never trip a detector (hints are additive; a
  quiet run's transcript is byte-identical).

## 8. Out of scope / rejected / deferred

- **Editing Observations or Actions** — falsifies the event log the breaker and budget
  derive from. Rejected outright.
- **Fork-and-replay** (clone the chat up to step N with the edited thought; re-run) —
  closer to the paper's experimental setup but redundant here given full-history resend;
  kept as the fallback only if Phase 0 falsifies the re-read assumption.
- **LLM-mediated editing** ("rewrite my reasoning to say X") — the point is a
  deterministic human override.
- **Failed-chat repair** (retract the bad thought on a `failed` chat, flip it runnable,
  re-run) — attractive, structurally possible, deferred until a real need shows up
  (YAGNI); the status guard is the only thing that would change.
- **Critic agent** — deferred per §5.2.
- **Host UI** — separate design.

## 9. Risks

| Risk | Mitigation |
|---|---|
| ruby_llm caches message content in memory (Phase 0 falsified) | fork-and-replay fallback; design explicitly gates on the spike |
| Provider rejects blank assistant turns (retract) | `"[retracted]"` neutral body substitute (§4.3) |
| Hint injection loops on a stubborn model | once-per-detector-per-turn guard (§5.1); breaker authority never overridden |
| Model confused by mid-trace voice change | the paper's core finding is the opposite — models realign to edited own-thoughts; smoke-verify per model family anyway (mistral-small's prompt sensitivity is a known trait) |
| Concurrent edit vs. resume race | status guard + the fence: an edit lands only on a parked tree; any resume acquires a fresh `run_at` after it |
| `content_before_edit` column drift with Assistant rows sharing the table | nullable, engine-only writes; Assistant models never read it |
