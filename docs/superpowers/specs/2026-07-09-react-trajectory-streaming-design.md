# ReAct Trajectory Step Streaming — Design

**Date:** 2026-07-09
**Status:** Approved (pending spec review)
**Depends on:** the per-turn `on_turn` listener seam added in the prior task
(`ReAct::Application::RunAgent#emit`, `ReAct.run(&on_turn)`,
`ReAct::Broadcaster#push` per-turn flush).

## Goal

Stream the assistant's reasoning trajectory — thought, action, observation —
to the chat UI as each turn completes, so staff see live progress instead of a
frozen "thinking…" indicator while a multi-step run works. The trace is
**ephemeral**: it is broadcast only (never persisted as chat history) and is
cleared the moment the final answer arrives.

## Decisions (locked)

1. **Full trace** — thought + action + observation (FinalAnswer excluded; the
   final answer is the real reply, not part of the trace).
2. **Per-turn batch** — the trace rides the existing `on_turn` seam, emitted
   once per completed turn. No new per-step transport.
3. **Ephemeral** — broadcast-only; cleared when the final answer lands.
4. **Transport = Approach A** — reuse the existing ephemeral `reply` seam.
   No new channel message type.
5. **Serialization lives in `ReAct::ChatJob`** — the engine hands the host raw
   domain `Step` structs; the host maps them to the wire shape.
6. **Render = steps list** — `EphemeralMessage` renders the trace as a small
   list, not a single collapsed line.

## Why the final-answer broadcast is in scope

Nothing in the ReAct path currently broadcasts the assistant's messages or
final answer to the UI (`re_act/models/message.rb` only carries a placeholder
comment; there is no reply broadcast anywhere in the ReAct path). An ephemeral
trace is unusable on its own: without a final answer arriving, the last turn's
trace never clears and the answer never reaches the conversation. So a
**minimal** final-answer reply broadcast is a required companion, included
here.

## Existing frontend contract (Approach A rides this as-is)

The ephemeral `reply` seam already exists and needs no routing changes:

- `CareAppContext.jsx` `received(data)` — a `reply` whose
  `content.status === "ephemeral"` calls `setEphemeralMsg(reply)`; any other
  `reply` calls `setEphemeralMsg(null)`. The clear-on-final-answer lifecycle is
  already implemented.
- `Chat/index.jsx` `addMessage` listener — appends every `reply` to the
  conversation **except** those with `content.status === "ephemeral"`
  (`Conversation/index.jsx:60-61` early-returns on ephemeral). So an ephemeral
  trace never pollutes chat history; the final non-ephemeral reply does append.
- `EphemeralMessage.jsx` — currently renders a single `message.text` shimmer
  line. This is the one component that changes.

## Architecture

### 1. Engine — enrich the `on_turn` payload

`RunAgent#emit` currently calls `on_turn.call(chat)`. Change it to hand the
host the turn's cumulative trajectory steps:

```ruby
def emit(on_turn, chat)
  on_turn.call(projection.from(chat).steps)
rescue => e
  Rails.error.report(e)
end
```

- `projection` is already injected via `ReAct::Import`. `projection.from(chat)`
  returns a `Domain::Trajectory`; `.steps` is the cumulative array of `Step`
  structs (`Thought`, `Action`, `Observation`, `FinalAnswer`) for this turn's
  run window.
- Emitted at both existing emit sites (after `first_or_continue`, and after
  each `continue` heartbeat), unchanged in placement — both already reflect
  post-heartbeat state.
- `NOOP_LISTENER` changes from `->(_chat) {}` to `->(_steps) {}` (arity
  preserved at 1). Best-effort semantics unchanged: a broken listener is
  reported and swallowed, never aborting the run.
- `ReAct.run` is unchanged — it forwards `&on_turn` verbatim.

**Boundary:** the engine hands out raw domain `Step` structs. It does **not**
know the wire shape. The host owns serialization (decision 5).

### 2. Host — `ReAct::ChatJob` serializes and broadcasts

The `on_turn` block grows from `{ Broadcaster.push }` to:

```ruby
ReAct.run(chat:, run_at: Time.zone.now, message:) do |steps|
  Broadcaster.push          # existing: flush the turn's touched records
  broadcast_trace(steps)     # new: ephemeral trajectory trace
end
```

`broadcast_trace` maps `Step` structs → neutral hashes and broadcasts an
ephemeral reply:

```ruby
def broadcast_trace(steps)
  entries = steps.filter_map { |step| trace_entry(step) }
  return if entries.empty?

  Assistant::ChatChannel.broadcast_to(
    Organization.current,
    reply: {
      role: "ai",
      content: {status: "ephemeral", steps: entries}
    }
  )
end

def trace_entry(step)
  case step
  when ReAct::Domain::Steps::Thought
    {type: "thought", text: step.text}
  when ReAct::Domain::Steps::Action
    {type: "action", tool: step.tool_name, arguments: step.arguments}
  when ReAct::Domain::Steps::Observation
    {type: "observation", content: step.content, success: step.success}
  end   # FinalAnswer → nil → filtered out
end
```

- Cumulative each turn: the frontend replaces the single ephemeral preview with
  the latest full trace, so it visibly grows as the run progresses. Stateless —
  no cursor bookkeeping.
- `Organization.current` is set in `perform` (`Current.organization`), so the
  broadcast scopes to the right tenant channel — same target
  `ReAct::Broadcaster` already uses.

### 3. Host — final-answer broadcast

After `ReAct.run` returns, when the run completed, broadcast the persisted final
assistant message as a **non-ephemeral** reply so the frontend clears the trace
(`setEphemeralMsg(null)`) and appends the answer to the conversation:

```ruby
envelope = ReAct.run(...) { |steps| ... }
broadcast_final_answer(chat, envelope)
clear_fence(chat, envelope)
```

```ruby
def broadcast_final_answer(chat, envelope)
  return unless envelope[:status] == :completed

  Assistant::ChatChannel.broadcast_to(
    Organization.current,
    reply: final_reply_for(chat, envelope)
  )
end
```

`final_reply_for` builds the reply shape the conversation expects
(`id`, `role: "ai"`, `text`, `time`) from the persisted final assistant message
on `chat.root` (the message the `FinalAnswer` step projects from), falling back
to `envelope[:message]` for the text. The exact serializer reuses existing
message-to-reply conventions where one exists; the implementation plan pins the
precise source of `id`/`time`.

### 4. Frontend — `EphemeralMessage` renders a steps list

Enhance `EphemeralMessage` to render `message.content.steps` as a small list
when present, falling back to `message.text` for the existing single-line use:

```jsx
export function EphemeralMessage({ message }) {
  const steps = message.content?.steps;
  return (
    <div className="flex items-end gap-2">
      <div className="… existing shimmer container …">
        {steps?.length ? (
          <ul className="… list styles …">
            {steps.map((s, i) => <TraceStep key={i} step={s} />)}
          </ul>
        ) : (
          <p className="… existing shimmer text …">{message.text}</p>
        )}
      </div>
    </div>
  );
}
```

`TraceStep` renders one entry by `type`:

- `thought` → `💭 {text}`
- `action` → `🔧 {tool}` with a ✓/✗ badge once its observation lands
- `observation` → success/failure marker (paired to the preceding action)

No changes to `CareAppContext.jsx` or `Chat/index.jsx` — routing and the
ephemeral-vs-persisted split already handle both message kinds.

## Data flow

```
RunAgent#advance (per heartbeat)
  └─ emit → on_turn.call(projection.from(chat).steps)   [raw Step structs]
       └─ ChatJob block:
            ├─ Broadcaster.push                          [touched records]
            └─ broadcast_trace(steps)                    [ephemeral reply]
                 └─ Assistant::ChatChannel.broadcast_to(org, reply: {content: {status: "ephemeral", steps}})
                      └─ CareAppContext → setEphemeralMsg(reply)
                           └─ EphemeralMessage renders steps list

ReAct.run returns (completed)
  └─ ChatJob#broadcast_final_answer
       └─ Assistant::ChatChannel.broadcast_to(org, reply: {non-ephemeral})
            └─ CareAppContext → setEphemeralMsg(null)     [clears trace]
                 └─ Chat/index.jsx addMessage → appends answer to conversation
```

## Error handling

- **Broken listener** — `emit` already reports-and-swallows; a serialization
  or broadcast failure inside `broadcast_trace` never aborts the specced run.
- **Suspended / failed runs** — `broadcast_final_answer` fires only on
  `:completed`. Suspension prompts (`awaiting_confirmation`/`awaiting_input`)
  keep their existing persistence path (`re_act.rb#record_suspension`) and are
  untouched here. A run that suspends mid-trajectory leaves the last ephemeral
  trace visible until the next turn resolves it — acceptable for an in-progress
  suspension (the confirm/ask prompt renders through its own path).
- **No steps yet** — `broadcast_trace` returns early when the turn produced no
  renderable entries (e.g. a pure-suspension turn), so no empty ephemeral
  bubble appears.

## Testing

**Backend (rspec):**

- `RunAgent#emit` / `on_turn` — the listener receives the cumulative `steps`
  array (update the 3 existing `on_turn` tests to the new arity; assert steps
  content, not `chat`). Real trajectory via `ReActFakes`/`ScriptedWorld`.
- `ChatJob` — with a scripted `ReAct.run` yielding steps, asserts an ephemeral
  `reply` broadcast per turn (`have_broadcasted_to(...).from_channel(
  Assistant::ChatChannel).with(a_hash_including("reply"))`) whose
  `content.status == "ephemeral"` and `steps` match the mapped entries, and a
  final non-ephemeral `reply` on completion. FinalAnswer excluded from trace
  entries.
- `ChatJob` — the existing per-turn `Broadcaster.push` twice-fired test stays
  green under the new block arity.

**Frontend (jest + RTL):**

- `EphemeralMessage` renders a steps list when `content.steps` is present
  (one node per entry, correct glyphs / success markers).
- `EphemeralMessage` falls back to `message.text` when no steps (existing
  behavior preserved).
- The clear-on-final-answer and skip-ephemeral-from-history behaviors are
  already covered by existing `CareAppContext` / `Conversation` tests — no new
  routing tests needed.

## Out of scope (YAGNI)

- Per-step (sub-turn) streaming — decision 2 fixes per-turn batching.
- Persisting the trace as chat history — decision 3 fixes ephemeral.
- A dedicated `{trace: […]}` channel message (Approach B) — decision 4 reuses
  the ephemeral `reply` seam.
- General message-broadcast wiring for the ReAct path (the `message.rb`
  placeholder) — only the minimal completed-run final-answer reply is wired.
- Streaming suspension prompts through the trace — they keep their existing
  path.
