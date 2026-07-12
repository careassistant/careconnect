# ReAct Streaming — Remaining Gaps — Design

**Date:** 2026-07-09
**Status:** Approved (pending spec review)
**Follows:** `2026-07-09-react-trajectory-streaming-design.md` (the shipped ephemeral-trace + final-answer feature). This design closes the deferred gaps flagged in that feature's final whole-branch review.

## Goal

Close the three deferred gaps from ReAct trajectory streaming:

1. **Live confirm/ask surfacing** — when a ReAct run suspends (`awaiting_confirmation` / `awaiting_input` / `paused`), broadcast the prompt and its options so the chat UI's existing confirm/ask affordances appear live, instead of the user seeing a stale trace and nothing until a page reload.
2. **Clear the stale trace on suspend/fail** — a run that suspends or fails currently leaves the last ephemeral trace shimmering until the next turn.
3. **Trace glyph accessibility** — the trace's status/category glyphs are `aria-hidden`, so screen-reader users lose observation success/failure and step category.

The engine is untouched. Everything lands in `ReAct::ChatJob` (host) plus a small frontend touch — the same host-owns-the-UI-boundary principle as the shipped feature: the engine emits domain outcomes; the host translates them to the wire and back.

## Locked decisions

- **Confirm UX = the existing hold-to-confirm gesture.** Requires the confirm options to carry `yes`/`no` values (what the gesture keys on) and a host-side normalizer that maps an affirmative reply back to the engine's canonical `"approve"`.
- **Affirmative matching is regex-only** (a small ReAct-owned anchored regex mirroring `Assistant::ConfirmGate::AFFIRMATIVE`) — NOT the semantic/embedding path. Consistent with ReAct's "confirmation is regex-matched, never LLM-decided."
- **Reload asymmetry accepted.** Live prompts show buttons; on reload the REST endpoint serves the persisted prompt *text* only (options are not persisted). The user can still approve/answer by typing. `record_suspension` is not changed.
- **Paused is not surfaced as a live prompt.** `route_decision` only resolves `awaiting_confirmation` / `awaiting_input` / `blocked`, and `paused` is not reachable from the chat UI today; surfacing Resume/Cancel buttons that the engine can't resolve would be speculative. `paused` falls into the trace-clearing bucket (stop the spinner, clear the trace) — no broken buttons.

## Background — what exists today

- **Engine side:** `ReAct.run` → `EnvelopeBuilder` always populates `options` for a decision state: `awaiting_confirmation` → `[Approve→"approve", Deny→"deny"]`; `awaiting_input` → the model's ask_user options (possibly empty); `paused` → `[Resume→"resume", Cancel→"cancel"]`. `ReAct.run`'s `record_suspension` persists a `kind: "confirmation"` assistant message (the prompt text, no options) for both `awaiting_confirmation` and `awaiting_input`, and broadcasts nothing (`ReAct::Message` has no broadcast callback, unlike `Assistant::Message`).
- **Decision side:** `ApplyDecision#confirm` approves **only** on the exact string `"approve"`; everything else denies and keeps the free text as the denial reason. There is no normalization at the resume boundary.
- **Frontend side:** `AIMessage` already renders confirm/ask affordances from `message.content.options` — a 2-option `yes`/`no` set drives the hold-to-confirm gesture; any other option list becomes tappable suggestions. `CareAppContext` routes a non-ephemeral `reply` to `setEphemeralMsg(null)` (clears the trace) and appends it; an ephemeral `reply` sets the live preview. The hold gesture sends the literal `"yes"`.

## Architecture

### 1. Host decision normalization (`ChatJob`, before `ReAct.run`)

After `chat = resume_or_spawn(...)`, normalize the outgoing message:

```
normalize_decision(chat, message):
  return message unless chat.root.status == "awaiting_confirmation"
  affirmative?(message) ? ReAct::Application::ApplyDecision::APPROVE : message
```

- `affirmative?` uses a frozen, anchored ReAct-owned regex (mirrors `ConfirmGate::AFFIRMATIVE`: `yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo`), so `"yes and book Bob"` never matches.
- Only affirmatives on an `awaiting_confirmation` chat are rewritten to `"approve"`. Non-affirmatives pass through unchanged → `ApplyDecision` denies and keeps the text as the denial reason.
- `awaiting_input` answers are free text and are never rewritten.

The normalized message is what `ReAct.run(message:)` receives.

### 2. Live suspension / terminal broadcast (extend `broadcast_outcome`)

`broadcast_outcome(chat, envelope)` branches on `envelope[:status]`:

- **`:completed` with a `:message`** → the final-answer reply (existing behavior), which clears the trace and appends the answer.
- **`:awaiting_confirmation` / `:awaiting_input`** → broadcast a **non-ephemeral** prompt reply:
  `{thinking: false, reply: {id, role: "assistant", content: {options: ui_options}, text: envelope[:message], time}}`.
  Being non-ephemeral, it clears the ephemeral trace (`setEphemeralMsg(null)`) and appends the prompt. `id`/`time` come from the already-persisted suspension message (`record_suspension`'s `kind: "confirmation"` row), so the live message and the reload message share an id.
  - `ui_options`:
    - `awaiting_confirmation` → `[{label: "Approve", value: "yes"}, {label: "Deny", value: "no"}]` (drives the hold gesture).
    - `awaiting_input` → `envelope[:options]` mapped to `{label:, value:}` (may be empty → free-text question, no suggestions).
- **Everything else** (`:paused` / `:failed` / `:halted` / `:closed`, or `:completed` without a message) → `{thinking: false, clear_trace: true}` — stop the spinner and clear the stale trace, no bubble appended.

New/changed private helpers in `ChatJob`: `normalize_decision`, `affirmative?`, `suspension_reply_for`, `suspension_message` (`chat.root.messages.by(:assistant).where(kind: "confirmation").order(:created_at, :id).last`), and `ui_options`. `broadcast_outcome` restructures into a `case` over status; the completed/final-answer path is preserved.

> Note for implementation: `envelope[:options]` is the `EnvelopeBuilder` `Option` set as it appears after `AgentResult#to_h`. The exact accessor for each option's label/value (struct method vs. hash key) is verified when writing the plan.

### 3. Frontend

- **`CareAppContext`** — one new branch in `received(data)`: `if ("clear_trace" in data) setEphemeralMsg(null)`. Confirm/ask prompt replies already clear the trace via the normal `reply` path; `clear_trace` covers the no-reply terminal cases.
- **No other confirm/ask frontend work** — `AIMessage`'s existing `content.options` rendering handles both the hold gesture (yes/no) and suggestion lists.
- **`EphemeralMessage` / `TraceStep` (Gap 3, a11y)** — each `aria-hidden` glyph gains an adjacent `sr-only` text alternative: "Thinking:" (thought), "Action:" (action), "Observation succeeded:" / "Observation failed:" (observation). The visible glyph and layout are unchanged.

## Data flow

```
User taps "Hold to confirm" → perform("ask", {message: "yes"})
  └─ ChatJob#perform
       ├─ chat = resume_or_spawn        (chat.root.status == awaiting_confirmation)
       ├─ message = normalize_decision(chat, "yes") → "approve"
       ├─ envelope = ReAct.run(message: "approve")   → ApplyDecision approves, run advances
       └─ broadcast_outcome(chat, envelope)
            → completed → final answer reply (clears trace, appends answer)

Run suspends awaiting_confirmation
  └─ ReAct.run persists kind:"confirmation" prompt (no broadcast)
       envelope[:status] == :awaiting_confirmation
  └─ broadcast_outcome → suspension_reply_for
       → {thinking:false, reply:{content:{options:[Approve→yes, Deny→no]}, text: prompt}}
            └─ CareAppContext: non-ephemeral reply → setEphemeralMsg(null) + append
                 └─ AIMessage: yes/no options → hold-to-confirm gesture

Run fails / halts
  └─ broadcast_outcome → {thinking:false, clear_trace:true}
       └─ CareAppContext: setEphemeralMsg(null), no bubble
```

## Error handling & edge cases

- **Denial reason preserved:** only affirmatives normalize to `"approve"`; a typed denial ("no, wrong time") passes through and `ApplyDecision` appends it as the denial reason.
- **No double-render:** the persisted suspension message is not broadcast by `ReAct::Message`; only `ChatJob`'s broadcast surfaces it live, and reload serves the persisted text via REST. Sharing the persisted id keeps React keys/scroll-dedup consistent.
- **Empty ask_user options:** `ui_options` yields `[]` → the frontend shows the question text with no suggestions; the user answers by typing.
- **`suspension_message` nil-safety:** if the persisted row is somehow absent, `id` is `nil` and `time` falls back to `Time.zone.now` (mirrors `final_reply_for`).

## Testing

- **ChatJob (rspec):**
  - `normalize_decision`: `"yes"` on an `awaiting_confirmation` chat → `ReAct.run` receives `"approve"`; a non-affirmative (`"no, later"`) passes through; an `awaiting_input` chat never rewrites its message.
  - `broadcast_outcome`: `awaiting_confirmation` → a `reply` whose `content.options` is the yes/no pair; `awaiting_input` → a `reply` carrying the model's options (and the empty-options case); a failed run → `{thinking: false, clear_trace: true}` and **no** `reply`.
- **Frontend (jest + RTL):**
  - `CareAppContext`/`received`: a `{clear_trace: true}` message clears `ephemeralMsg`.
  - `EphemeralMessage`: each `TraceStep` exposes its `sr-only` label (thought/action category, observation succeeded/failed) while the glyph stays `aria-hidden`.

## Out of scope

- **Pre-existing `sending` state never clears on the ReAct path** (discovered during design). `CareAppContext` clears `sending` only on a `role: "user"` reply echo, which the ReAct path never broadcasts — this predates and is independent of these gaps (it affects the already-shipped final answer equally). Tracked separately, not fixed here.
- **Persisting suspension options** for full reload fidelity (buttons after reload) — the reload asymmetry is accepted.
- **Surfacing failure text to the user** — a failed run clears the trace and stops the spinner but shows no error bubble; a user-facing error message is a separate concern.
- **Paused resume UI** — `paused` only stops the spinner and clears the trace; wiring a Resume/Cancel affordance (and the engine's paused-resume decision path) is separate.
