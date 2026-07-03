# ReactAgent Gap Fixes — Design

Date: 2026-07-03
Status: draft — pending user review
Scope: gaps 1 and 2 from `docs/assistant/react-agent-feature.md` §9 (Known
gaps): the repeated-failure breaker and the `queue_customer` error
contract. Gaps 3–5 are explicitly deferred (see Out of scope).

## Context

`Assistant::ReactAgent` is live: `ChatChannel#ask` dispatches to
`ReactChatJob` → `ReactAgent`, replacing `ChatAskJob` → `Orchestrator` at
the channel level (Orchestrator remains in the codebase, untouched).

Implementation order: **1 → 2**. The two slices are independent; slice 1
is the user-facing behavior fix, slice 2 a contract cleanup that also
feeds slice 1 a better error to narrate.

---

## Slice 1: repeated-failure breaker

### Problem

Nothing stops the loop from retrying an identical failing tool call. The
observed failure mode (doc §9.2): the model retried the same failing
`queue_customer` until `MAX_ITERATIONS` and surfaced the generic
`ITERATION_CAP_REPLY`, hiding the actual error from staff.

### Design

`drive` tracks failure signatures across its iterations in a local
structure (no cross-turn state, no `ai_session` writes):

- Signature: `[step.action, step.action_input]` (exact hash equality —
  YAGNI on fuzzy matching; the observed mode is *identical* retries).
- After `act`, if the observation is a Hash with an `:error` key, record
  the signature.
- Before executing a step whose signature has already failed **twice**
  (i.e. this would be the third identical attempt), break.

On break, force-finalize with one last LLM call:

```
Observation: {…the repeated error…}
This exact action has now failed twice with the same error. Do NOT retry
it. Produce final_answer explaining the problem to the staff member.
```

- If that response parses and is `final?` → return its answer (normal
  `finalize`).
- If it fails to parse, isn't final, or raises → fall back to a
  deterministic envelope:
  `envelope(:failure, "I couldn't complete <action> — <error message>.")`
  built in Ruby from the recorded observation. The step chat is closed on
  this fallback path (matches the iteration-cap close).

Threshold constant: `REPEAT_FAILURE_LIMIT = 2`, frozen, on `ReactAgent`.

### Tests

- Stub a tool to always return `{error: :provider_unavailable, …}` and the
  LLM to keep emitting the same step: loop stops after the second failure,
  the third `ask` is the force-finalize prompt (assert prompt content), and
  a final answer mentioning the error is returned — well before the
  8-iteration cap.
- Force-finalize response is garbage → deterministic fallback envelope,
  step chat closed.
- A *different* failing step (changed input) does not trip the breaker.

---

## Slice 2: `queue_customer` error contract

### Problem

The calendar overlap error is `WorkingHours::InvalidConfiguration` (from
the `working_hours` gem — raised during queue-position/schedule math via
`Calendar::Event#queue_with_details`), **not** `ActiveRecord::RecordInvalid`
— so it escapes the tool's existing rescue and reaches the LLM as a generic
`{error: :tool_failure, message: "Invalid range …"}` from `act`'s blanket
rescue. (The doc's §9.3 wording misattributed this; correct it.)

### Design

In `Tools::QueueCustomer#execute`, add:

```ruby
rescue WorkingHours::InvalidConfiguration => e
  {error: :scheduling_conflict, message: e.message}
```

alongside the existing `RecordInvalid` rescue (which should also gain a
structured key: `{error: :invalid, message: e.to_s}` — it currently returns
the raw string as the error *key*, which no consumer can match on). No
blanket `rescue StandardError` in the tool — only the two known classes;
everything else stays `act`'s responsibility.

Add `scheduling_conflict: "That time conflicts with the provider's
schedule."` to `Orchestrator::FastPath::ERROR_MESSAGES` so the fast path
humanizes it too (`queue_customer` is in its `:queue_new` chain).

### Tests

- Tool spec: stub `queue_with_details`/`save!` to raise
  `WorkingHours::InvalidConfiguration` → `{error: :scheduling_conflict,
  message: …}` returned (no raise).
- `RecordInvalid` → `{error: :invalid, message: …}`.
- Fast-path humanization: `scheduling_conflict` maps to the new copy.

---

## Cross-cutting

- **No new LLM providers/models.** Slice 1 adds at most one extra call on
  the already-failing path; slice 2 is zero-LLM.
- **No `ai_session` schema changes.** Slice 1's tracking is loop-local.
- **Docs:** each slice updates its `react-agent-feature.md` §9 item as it
  lands (§9.2 closed; §9.3 closed with the corrected root cause).
- **Testing baseline:** deterministic-first in `react_agent_flows_spec.rb`
  / tool specs; the only candidate for a new VCR cassette is slice 1's
  force-finalize narration if a live-model example is wanted (optional).
- **Rubocop** on every changed file.

## Out of scope (deferred gaps)

- **Gap 3** — `SESSION_START_REQUEST` regex replacement. Noted for later:
  the doc's "reuse the category classifier" suggestion doesn't map
  (`session_ops` includes cancel/transfer/finish, not just starts), there
  are zero recorded misses, and false positives are the safe direction
  (an extra disambiguation menu).
- **Gap 4** — Orchestrator integration: CommandParser fast-path port,
  classifier pre-gate, and the graduation/deprecation decision. NB: the
  fast path is a live regression under ReactAgent (frontend command
  templates went from 0 LLM calls to 1–8) — deferred, not dismissed. The
  doc's §9.5 text is also stale (ReactAgent DOES handle reset and
  discourse continuity now).
- **Gap 5** — "yes but…" confirmation amendments. If picked up later, note
  the ordering hazard found during design review: any amendment check must
  run *before* `ConfirmGate.affirmative?`, whose embedding fallback can
  classify "yes but change X" as a plain affirmative and execute the
  original, unamended step. Detection sketch: anchored affirmative-prefix
  regex + trailing change text, with a politeness-filler exclusion so
  "yes please" stays a plain approval; the amended step must re-gate.
- Repeated-*success* loop detection (no observed failure mode).
