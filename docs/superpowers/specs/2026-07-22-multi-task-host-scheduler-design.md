# Multi-Task Assistant — Option Y: Host Scheduler over Independent Task-Chats

**Date:** 2026-07-22
**Status:** Draft (design exploration — sibling of the Option X spec
`2026-07-22-multi-task-manager-agent-design.md`; both supersede
`2026-07-22-react-defer-and-switch-design.md`, the narrow single-chat fix)
**Related:** `app/domains/re_act/ARCHITECTURE.md` (cascade, fence, chat status
state machine), `app/domains/re_act/README.md`, `app/domains/re_act/agents/assistant_agent.rb`.

## 1. Problem

A ReAct root chat handles **one task at a time**. While a confirmation is
parked, the next staff message is force-fed as the decision that resolves it
(`re_act.rb:24`); a genuinely new request is coerced into a denial and the
sub-agent rationalizes it (see the superseded defer-and-switch spec §1 for the
live transcript). The deeper want — the branch is `re_act-chat-multi-task` — is
to let one staff member **juggle several tasks**: start Neil's session (parked on
a confirmation), queue Mark, ask about Bob's booking, and pick any of them back
up — without losing context or intent.

## 2. Core idea

**A task is an independent `AssistantAgent` root chat.** The "manager" is a
**deterministic host scheduler** — not an LLM — that owns the set of task-chats
for a conversation, routes each staff message to the right one (or spawns a new
one), and renders the task list. The ReAct **engine is untouched**: each
task-chat is an ordinary AssistantAgent tree whose suspend/resume/cascade already
work; parking one task never touches another because they are separate trees with
separate fences.

```
Conversation (one staff member, one ChatChannel surface)
├── task-chat A   AssistantAgent root — parked awaiting_confirmation ("start Neil")
├── task-chat B   AssistantAgent root — active ("queue Mark")
└── task-chat C   AssistantAgent root — completed ("Bob's booking?")
        ▲ host scheduler routes each message to one task-chat, or spawns a new one
```

The original bug is fixed structurally: "queue Mark" is **never routed to Neil's
parked chat**, so it can never be mis-read as a denial. Resuming Neil continues
his chat from its exact parked state — full context, no re-run.

## 3. The scheduler (host, deterministic)

`ReAct::ChatJob` becomes a scheduler. Per incoming staff message, in order:

1. **`RESET`** → close every task-chat for the conversation (existing recursive
   `close!` per chat), clear the task list.
2. **Explicit task selection** (`resume <n>` / a tapped task in the UI) →
   route the message to that task-chat.
3. **Response to the focused task** — if the most-recently-active task-chat is
   parked awaiting a prompt, is this message a response to it?
   `ResponseGate.response_to?(message, options: focused_pending_prompt)` →
   route to it as decision/answer (the common case: staff answering the thing
   they were just asked).
4. **Response to another parked task** — rank the message against every *other*
   parked task's pending prompt (`Reranker`); a clear winner → switch focus to
   that task and route the message to it.
5. **Otherwise → new task** — spawn a fresh `AssistantAgent` root, make it the
   focused task, run it.

Steps 3–5 reuse the ported cross-encoder detector (§5). Recency bias (the
"focused" task) keeps the common single-task path cheap and unambiguous; the
`Reranker`-against-N step only runs when the focused task doesn't claim the
message.

**"Focus"** replaces the single-active-chat assumption: exactly one task is
*focused* (the one a bare message defaults to); execution stays sequential (at
most one task-chat runs per message — consistent with the earlier one-thread
decision). Switching focus is a host bookkeeping update, never a chat mutation.

## 4. Persistence — `ReAct::Task`

```
create_table :re_act_tasks do |t|
  t.references :account,   null: false           # the conversation owner
  t.references :task_chat, null: false            # FK → assistant_chats (an AssistantAgent root)
  t.string  :label,   null: false                 # human display, from the chat's first request / pending prompt
  t.integer :status,  null: false, default: 0     # active | parked | done | cancelled
  t.integer :position                              # ordering in the list
  t.timestamps
end
```

- A `Task` is a thin **reference to an AssistantAgent root chat** plus display
  metadata — not a copy of its state. The chat is the source of truth; `status`
  mirrors it (`active`/`parked` from the chat's ReAct status, `done` on
  completion).
- `label` is captured cleanly at creation from the staff's opening request, and
  refreshed to the pending-prompt text when the task parks (so the list reads
  "start Neil's session — needs confirmation").
- Lifecycle: created on spawn; `parked` when its chat suspends; `active` when
  focused/running; `done` on completion; `cancelled` on `RESET`/close or idle
  rollover.

Grouping is per-account for v1 (all a staff member's task-chats form one
conversation). A future `Conversation` grouping id is a drop-in if concurrent
conversations are ever needed — out of scope now.

## 5. Detection port (ReAct domain)

Copy the **bounded-options** answer-vs-shift path into ReAct — no new
`Assistant::` dependency beyond the existing `Assistant::ChatChannel`:

| Ported | From | Keeps |
|---|---|---|
| `ReAct::Infrastructure::Reranker` | `Assistant::Reranker` | `rank(query, docs)` over `informers` `jina-reranker-v2-base-multilingual`; `Reranker::Error` |
| `ReAct::Infrastructure::ResponseGate` | `Assistant::ResponseGate` | `response_to_options?` + `picks_context?` (SENTINEL/margin) |

Safe-default retained: on `Reranker::Error`, treat as a response to the focused
task (never silently spawn a rogue new task). Regex fast-paths (`AFFIRMATIVE`,
`RESET`, a new `resume` keyword) run ahead of the cross-encoder exactly as in
`ChatJob` today.

## 6. Task-list view and reminders (host)

- **View:** derived each turn from `Task` rows + task-chat statuses — the focused
  task plus every parked/pending task. Rendered as a switchable list in the chat
  UI (host frontend concern; the broadcast carries the list in `content`).
- **Reminder:** when the focused task completes and other tasks are still parked,
  the host appends a one-shot line naming them ("You still have: *start Neil's
  session* — needs confirmation"), composed from `label`. No LLM involved.
- **Switching:** a tapped task or `resume <n>` refocuses and routes; a bare
  `resume` refocuses the oldest parked task.

## 7. Why no engine change

Each task-chat is a normal AssistantAgent tree. Suspension parks *that tree*
only (its own root fence); other task-chats are untouched because they are
independent trees. The scheduler never reaches inside a tree — it only chooses
which tree to drive and reads their statuses. `AgentTool`, cascade,
`find_or_spawn`, and the fence all keep their current semantics unchanged.

## 8. Costs / risks

| Concern | Assessment |
|---|---|
| Host refactor: one engaged root → N task-chats | Real but contained — `resolve_chat` becomes `resolve/route`, plus the `Task` model and list view. No engine risk. |
| Routing among N parked tasks | The genuine hard part. Recency bias handles the common case; `Reranker`-against-N handles the rest; a tie/no-clear-winner falls back to a disambiguating `ask` or "new task". Deterministic and testable. |
| Frozen-arg staleness on delayed resume | A confirmation approved much later executes frozen args; `ApplyDecision#approve` re-validates via `#call`, so never a bad write — at worst re-hits the conflict and the task's own agent replans. |
| No holistic natural-language task narration | The scheduler renders the list mechanically; each task-chat only talks about *its own* task. There is no agent that "talks about your tasks" as a set — that is Option X's distinguishing value. |
| Task-list UI | New frontend surface (see/switch tasks) — needed for the multi-task experience regardless of option. |

## 9. Testing

- Scheduler routing: table-driven specs over (focused-task state × message) →
  {route-to-focused, switch-to-other, new-task}, including the `Reranker::Error`
  safe-default.
- Independence: two parked task-chats; a message resolving one leaves the other
  byte-identical.
- Resume preserves context: a parked task-chat resumed continues from its exact
  state (codes/sub-agent history intact), not a re-run.
- Regression: a single-task conversation behaves exactly as today (one focused
  task, no list surfaced).

## 10. Out of scope

- Concurrent *execution* of tasks (still sequential — one runs per message).
- Cross-conversation grouping.
- LLM-authored task management (that is Option X).
