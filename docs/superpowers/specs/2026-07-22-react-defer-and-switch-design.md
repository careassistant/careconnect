# ReAct Defer-and-Switch — Handling a New Request While a Confirmation Is Pending

**Date:** 2026-07-22
**Status:** Draft (design approved, pending spec review)
**Related:** `app/domains/re_act/ARCHITECTURE.md` (confirmation gate, cascade,
chat status state machine), `app/domains/re_act/README.md` (envelope contract,
resume flow), `app/domains/assistant/ARCHITECTURE.md` (§ local `informers`
detectors — the source of the ported `ResponseGate`/`Reranker`),
`app/domains/re_act/spec-thought-editing-correction-design-pending.md` (sibling
parked-chat feature; shares the "don't corrupt the projection" discipline).

## 1. Problem

A ReAct root chat holds exactly one pending interaction at a time. While a
confirmation is parked, the engine treats the **next user message as the
decision that resolves it** (`re_act.rb:24`, `decision = message if
chat.root.resumable?`). There is exactly one deterministic escape — `RESET`
(`reset`/`restart`/`start over` → close the whole tree, `chat_job.rb:30`).

There is no path for "I want to do something *else* now, keep that confirmation
for later." A message that is neither an approval nor a `RESET` is force-fed to
`ApplyDecision` as a **denial with the text smuggled in as the reason**
(`apply_decision.rb:103-104`):

```
base = "User denied: #{tool_call.name}(#{tool_call.arguments.to_json})"
decision.to_s == "deny" ? base : "#{base} — #{decision}"
```

### 1.1 The observed failure

Live transcript (root `AssistantAgent #37`, session cascade parked on
`start_queued_session`):

```
[pending] SessionAgent #40 awaiting_confirmation — "Start Neil's session with Alice Cruz — confirm?"
user: "queue customer mark"
tool:  "User denied: start_queued_session({"session_code":"Q74lN",...}) — queue customer mark"
```

`"queue customer mark"` — a brand-new request to queue a *different* customer —
became the free-text reason of a denial. The sub-agent then **rationalized**
the "denial" (walked its busy-provider path as if the start had been rejected),
and the user's actual intent was destroyed. Nothing queued Mark; nothing
recorded that starting Neil was still wanted.

The root defect is that the engine cannot distinguish three things a parked
confirmation can receive: an **approval**, a **denial** (optionally with a
reason), and a **genuinely new task**. It collapses the third into the second,
lossily.

## 2. Decision summary

1. **Detection lives in the host, deterministic-first, then local ML — no
   remote LLM.** `ReAct::ChatJob` classifies a message arriving on a parked
   root: affirmative regex → approve; leading-negative regex → deny; `RESET` →
   close; **otherwise** a local cross-encoder decides *responds-to-the-prompt*
   vs *new-intent*. A response → deny (reason preserved); not a response →
   **defer**.
2. **The detector is ported into the ReAct domain** — a minimal copy of
   `ResponseGate` (bounded-options path) + `Reranker` over the `informers`
   `jina-reranker-v2-base-multilingual` cross-encoder. ReAct stays
   self-contained; the only surviving `Assistant::` dependency in the host job
   remains `Assistant::ChatChannel`.
3. **Deferral is a first-class engine operation**, not an LLM tool and not an
   ad-hoc host mutation. A blocked tree cannot run the loop, so no tool can
   fire; the host applies `defer` deterministically (sibling of approve/deny).
4. **Defer captures the original request, neutralizes the parked subtree, and
   redirects to the new turn** in one operation. The original staff request is
   snapshotted into a small `Task` record at the one moment it is
   unambiguous; the pending marker(s) are stamped with a neutral,
   non-rationalizable observation; the parked subtree is `close!`d; the new
   message runs as a fresh turn.
5. **Re-offer by re-running the original request fresh** (stale-aware), never by
   resurrecting frozen `ToolCall` args. A `resume`/`retry` keyword pops the
   oldest pending `Task` and replays its text through the root.
6. **A one-shot reminder** surfaces when the tree returns to idle after the
   substitute request; the deferral stays resumable by keyword regardless.
7. **No new chat status.** A small host-authored `Task` record carries the
   set-aside request, its lifecycle, and the reminder text; the spent subtree is
   simply `close!`d.
8. **A lean multi-task view (choice B).** Deferrals are surfaced as a `Task`
   list, but only **deferred** tasks are persisted — the **active** task is the
   live turn, derived, never a row. The view a user sees (active + pending) can
   show several tasks while at most one row per deferral exists on disk. The list
   is host-authored and deterministic — never an LLM tool (that is Layer 3, §9).

## 3. Detection (host)

### 3.1 Where and why

Detection belongs in `ReAct::ChatJob` (`chat_job.rb`), which already decides
approve/deny/passthrough while a chat is parked. The ReAct *engine* stays
framework-agnostic and never learns about this — it only exposes the defer
operation the host calls (§4).

Detection runs whenever the root is **parked awaiting a human turn** — the
resumable states that carry a pending prompt: `awaiting_confirmation`,
`blocked`-with-a-descendant-`awaiting_confirmation` (`pending_confirmation?`,
`chat_job.rb:358`), and `awaiting_input`. (`paused` is excluded — it is not
surfaced as a prompt, `chat_job.rb:42`.) The parked kind selects the branch,
because a confirmation and an ask are answered differently:

```ruby
def classify_parked_message(root, message)
  if pending_confirmation?(root)
    return :approve if affirmative?(message)         # existing regex fast-path
    return :deny    if negative?(message)            # new: leading-negative regex → clean deny
    responds_to?(message, confirm_labels) ? :deny : :new_intent
  elsif root.status == "awaiting_input"
    responds_to?(message, pending_ask_options(root)) ? :answer : :new_intent
  else
    :answer                                          # not parked on a prompt → ordinary turn
  end
end
```

- `affirmative?` — unchanged (`ChatJob::AFFIRMATIVE`, `chat_job.rb:23`).
- `negative?` — new anchored regex mirroring `AFFIRMATIVE`'s discipline:
  `/\A\s*(no|nope|don't|do not|deny|cancel|stop|hindi|huwag)\b/i`. A **leading**
  negative so `"no, she's on leave"` cleanly denies with its reason, while
  `"queue customer mark"` does not match.
- `responds_to?` — the ported cross-encoder (§3.2). For a confirmation the
  context docs are the two labels (`Approve`/`Deny`); for an ask they are the
  pending `ask_user` options, recovered from the parked chat's
  `pending_tool_call.arguments["options"]` (empty options ⇒ any non-empty reply
  counts as an answer, matching a free-text ask).

Verdicts route as: `:approve`/`:deny`/`:answer` → the existing `ReAct.run`
decision/answer path, unchanged; `:new_intent` → the defer path (§4). `RESET`
and the new `resume` keyword (§6) continue to short-circuit ahead of all of this
(`chat_job.rb:62`).

The prior `awaiting_input` behavior — a new-topic message force-fed as the ask
*answer* (`ApplyDecision#answer` stamps it `tool_success: true`, the model
proceeds as if answered) — is the same lossy coercion as the confirmation bug,
and this branch fixes both.

### 3.2 The ported detector

Only the **bounded-options** answer-vs-shift path is needed, because a
confirmation always has fixed labels (`Approve`, `Deny`). That path
(`response_gate.rb` `response_to_options?` → `picks_context?` → `Reranker.rank`)
depends **only** on the cross-encoder — not on `Embedder`, `CategoryCentroids`,
`CentroidClassifier`, `PendingPromptContext`, or the bi-encoder `topic_shift?`.
The port is therefore small:

| Ported into ReAct | From | Keeps |
|---|---|---|
| `ReAct::Infrastructure::Reranker` | `Assistant::Reranker` | `rank(query, docs)` over `Informers.pipeline("reranking", "jinaai/jina-reranker-v2-base-multilingual")`; `Reranker::Error` |
| `ReAct::Infrastructure::ResponseGate` | `Assistant::ResponseGate` | `response_to_options?(reply, labels)` and its private `picks_context?` (SENTINEL + margin); **drops** the open-ended `response_to_prompt?`/pronoun/catalog machinery we don't use |

Rationale for copy-paste over reuse: keeps ReAct's stated self-containment
(`README.md` — "ReAct knows nothing about care_connect's domain models"), and
avoids widening the host's `Assistant::` surface beyond `ChatChannel`. The
duplicated code is ~40 lines and depends only on the `informers` gem.

`ResponseGate.response_to_options?` already **safe-defaults to `true`** on
`Reranker::Error` ("treat as a response, never silently drop the prompt") —
retained verbatim. So a model/embed failure degrades to **today's behavior**
(the message is treated as a decision → deny-with-text), never to a silent
defer.

## 4. The defer operation (engine)

### 4.1 Facade

```ruby
ReAct.defer_and_run(chat:, run_at:, message:, &on_turn)   # host calls this on :new_intent
ReAct.resume_deferred(chat:, run_at:, &on_turn)           # host calls this on the resume keyword
```

Both return the standard envelope hash. `defer_and_run` is only ever called by
the host after `classify_parked_message` returns `:new_intent`, i.e. only when
the root is parked awaiting a human turn (a confirmation or an ask).

### 4.2 `Application::DeferPending`

A new application service (SRP: `ApplyDecision` *resolves* a pending action;
`DeferPending` *sets it aside and redirects*). `DeferPending.call(chat:)`:

1. **Locate** the parked node: the tree member in `PENDING_STATUSES`
   (`run_agent.rb:187`). For `awaiting_confirmation` that is a descendant (or the
   root itself); for `awaiting_input` it is the root.
2. **Capture** the original request — `chat.root.messages.by(:user).untagged.last`
   — into `Task.create!(root_chat_id: chat.root.id, request:
   captured_text, status: :pending)`. This is unambiguous **here**: the decision
   path does not persist the incoming message (`re_act.rb:25` only persists when
   `decision.nil?`), so at defer time the root's last untagged user turn is still
   the deferred request, not the new one.
3. **Neutralize** every unstamped pending marker up the chain (the parked node's
   marker, and — for a cascade — the root's in-flight delegation marker):
   `marker.update!(content: NEUTRAL_STANDDOWN, tool_success: false)`, where
   `NEUTRAL_STANDDOWN = "(set aside by staff — no action taken; may be retried
   later)"`. Stamping the root's delegation marker is **required** regardless of
   any label question: a `tool_call` row with no tool result is an invalid
   transcript ruby_llm rejects on the next `complete`. Neutral wording is the
   whole point — it reads as "stood down", giving the model nothing to
   rationalize (contrast the `"User denied: … — queue customer mark"` bug).
4. **Retire** the parked subtree: `parked_node.close!` when the parked node is a
   descendant (recursive over its own subtree). For a root-level `awaiting_input`
   there is no subtree to close — only the marker stamp.
5. **Free the root**: `chat.root.running!` — the pending action is now resolved
   (neutral-stamped) and the subtree retired, so the root is no longer
   `resumable?`. This is momentary and within the same job: `defer_and_run`
   immediately calls `run`, whose `decision = message if chat.root.resumable?`
   then evaluates to `nil` (root not resumable), so the message rides as a fresh
   turn; `advance` re-sets `running!` idempotently.

### 4.3 `defer_and_run` composition

```ruby
def defer_and_run(chat:, run_at:, message:, &on_turn)
  return superseded_envelope(chat) if stale?(chat, run_at)

  Application::DeferPending.new.call(chat:)          # §4.2 — root no longer resumable after this
  run(chat:, run_at:, message:, &on_turn)            # message now rides as a fresh untagged turn
end
```

After `DeferPending`, `run`'s `decision = message if chat.root.resumable?` is
`nil` (root not resumable), so `persist_plain_message` writes `"queue customer
mark"` as an ordinary user turn and the loop advances normally. The neutralized
delegation sits **before** the new turn's anchor, so `TrajectoryProjection`'s
turn-scoping (since last untagged user message) excludes it from the new turn's
`action_count`/`failure_streak` while it remains in LLM history as context.

### 4.4 Resume

```ruby
def resume_deferred(chat:, run_at:, task_id: nil, &on_turn)
  scope = Task.pending.for_root(chat.root)
  task  = task_id ? scope.find_by(id: task_id) : scope.order(:created_at, :id).first
  return no_deferral_envelope(chat) unless task

  task.update!(status: :resumed)
  run(chat:, run_at:, message: task.request, &on_turn)       # replay original text, fresh
end
```

`task_id` is optional: omitted, it pops the oldest pending task (the keyword
path, §6.2); supplied, it resumes a specific one (the task-list pick affordance).

Re-running the original text re-resolves codes and re-hits the gate — a **new**
Approve/Deny card reflecting the world **now** (Alice free or still busy),
rather than a resurrected frozen action the engine explicitly refuses to
preflight against live state (ARCHITECTURE.md — busy-ness is validated on
approve, not parked). If the situation has changed (Neil already served), the
fresh run reports that cleanly instead of executing a stale write.

## 5. Persistence — `ReAct::Task`

### 5.1 What a Task is (and isn't)

A **Task** is one tracked staff intent for a root conversation. The list widens
the narrow "deferred action" into the multi-task view the branch name promises —
but **leanly** (design choice B): only **deferred** tasks are persisted; the
**active** task is the live turn, derived, never a row.

| Task | Persisted? | Source |
|---|---|---|
| **active** — what the root is working on now | no — it *is* the current turn (`root.messages.by(:user).untagged.last`) | derived |
| **deferred** — set aside, awaiting resume | yes — one `Task` row | `DeferPending` (§4.2) |
| **done** — a completed turn | no — not tracked | — |

So in the worked example, the list shows **two** tasks — *active:* "queue Mark"
(derived from the live turn) and *deferred:* "start Neil's session" (one row) —
but only **one row** exists on disk. Most requests complete without ever
deferring, so they never touch the table at all.

**Not an LLM tool.** Task rows are written only by the engine's deterministic
defer/resume operations, invoked by the host — never by the model via tool-use
(§4, and the blocked-tree constraint that forbids it). The list steers control
flow, so it stays host-authored. An agent-facing task tool (add/complete/reorder)
is Layer 3, out of scope (§9).

### 5.2 Model

A small dedicated model over a new table, deliberately **outside** the message
log so the engine's projection / `order_messages_for_llm` / turn-anchoring
semantics stay untouched (the ReAct design's highest-value invariant, and the
explicit lesson of the sibling thought-editing spec):

```
create_table :re_act_tasks do |t|
  t.references :root_chat, null: false          # assistant_chats FK (root only)
  t.text    :request, null: false               # the staff's original request text
  t.integer :status,  null: false, default: 0   # pending | resumed | cancelled
  t.timestamps
end
```

```ruby
class ReAct::Task < ApplicationRecord
  enum :status, {pending: 0, resumed: 1, cancelled: 2}, default: :pending
  belongs_to :root_chat, class_name: "ReAct::Chat"
  scope :for_root, ->(chat) { where(root_chat_id: chat.root.id) }
end
```

Every persisted row is a deferred task, so no `origin` column is needed under
choice B — if a second task source ever appears (user-added, agent-planned),
that is when an `origin`/`kind` column earns its place, not before.

### 5.3 Lifecycle

- **create** — `pending`, by `DeferPending` (§4.2), holding the deferred
  request's text.
- **resumed** — by `resume_deferred` (§4.4).
- **cancelled** — cascade from `Chat#close!` / `ChatJob#reset_chat`: all
  `pending` rows `for_root` are cancelled when the root tree is closed or reset,
  so a stale task never re-surfaces on a fresh conversation.

Multiple deferrals are allowed (defer Neil, handle Mark which itself suspends,
defer Mark) — several `pending` rows coexist. `resume` pops the oldest
`pending` (§4.4); the task-list view (§6) shows all of them alongside the
derived active task.

## 6. Task-list view and reminder (host)

### 6.1 The view

The multi-task view is host-derived, never a stored list: at any moment it is
the **derived active task** (the live turn, if the tree is running) plus the
**stored pending tasks** (`Task.pending.for_root(root)`, oldest first). In the
worked example, mid-run the view is *active: "queue Mark"* + *pending: "start
Neil's session"*; at idle it is just the pending set. This is presentation only
— it reads existing rows and the current turn, and writes nothing.

### 6.2 The reminder

When a turn returns the tree to idle — envelope `:completed` and no
suspension holding the tree — and `Task.pending.for_root(root)` is non-empty,
`ChatJob#broadcast_outcome` appends a **one-shot** reminder to the final reply,
naming the pending task(s):

> "You still have a task waiting: *start Neil's Haircut with Alice*. Reply
> **resume** to pick it up."

- Surfaced **once**, on the completion immediately following the defer's
  substitute request. No per-turn re-nag — rows stay `pending` and `resume`
  works at any later point regardless of whether the reminder is on screen.
- The `resume`/`retry` keyword is a new anchored regex in `ChatJob`, mirroring
  `RESET`: `/\A\s*(resume|retry|continue)\s*[.!]?\s*\z/i`, checked ahead of
  `normalize_decision`. On match, the host calls `ReAct.resume_deferred`, which
  pops the oldest `pending` task (§4.4). Selecting a *specific* task when several
  are pending is a host-UI affordance (tap a task in the view) layered on the
  same `resume_deferred(task_id:)` operation — left to the frontend, out of this
  spec.

If the substitute request *itself* suspends (needs its own confirmation/ask),
the tree is not idle, no reminder fires, and the pending task simply waits — the
one-pending-prompt-at-a-time invariant is preserved throughout.

## 7. Interaction with existing mechanisms

| Mechanism | Interaction |
|---|---|
| `RESET` | Still wins outright; also cancels pending `Task`s for the root (§5). |
| `run_at` fence | `defer_and_run`/`resume_deferred` peek `stale?` at the top exactly like `run`; a superseded dispatch writes nothing (no `DeferPending`, no `Task`). |
| Cascade | `DeferPending` neutralizes the same markers the cascade set; `close!` removes the descendant from `blocked_outcome`'s tree-search so the root unblocks. |
| Delegation reuse | The retired subtree is never reused: `find_or_spawn` keys idempotency on `spawning_tool_call_id` and reuse on `:active` status — a `closed` child matches neither, so resume's fresh delegation spawns a new child (correct). |
| `ApplyDecision` | Untouched. Defer is a separate service; approve/deny/answer behavior is unchanged, so every existing confirm/deny/resume spec stays green. |
| Thought-editing (pending sibling) | Independent. Both touch parked chats but through disjoint channels — that design edits the trace; this one sets a pending action aside. No shared code. |

## 8. Testing

- **Detector (ported):** port `Assistant::ResponseGate`'s options-path specs +
  `Reranker` specs into ReAct; unit-test `classify_parked_message` across
  affirmative / leading-negative / new-intent / response-that-isn't-affirmative
  (confirmation branch) and answer / new-intent (`awaiting_input` branch),
  including the `Reranker::Error` safe-default (→ `:deny`/`:answer`, today's
  behavior).
- **Defer operation (engine):** `ReActScripted` (no-LLM, deterministic) drives a
  parked confirmation cascade in the existing `cascade_spec` shape, then a
  `:new_intent` message. Assert: (a) `Task` created with the original
  request text; (b) every pending marker carries `NEUTRAL_STANDDOWN`,
  `tool_success: false`; (c) the descendant subtree is `closed`; (d) the
  sub-agent does **not** rationalize (no busy-path replan appears); (e) the new
  message runs as a fresh turn (its own `action_count` starts at 0).
- **`awaiting_input` defer:** same, with the ask parked on the root — asserts no
  subtree close, marker neutralized, fresh turn runs.
- **Resume:** `resume_deferred` replays the stored text → re-hits the gate → new
  confirmation envelope; `Task` flips `resumed`.
- **Reminder + keyword (host):** `ChatJob` spec — reminder broadcast fires once
  on idle with a pending deferral; `resume` keyword routes to `resume_deferred`;
  `RESET`/`close!` cancels pending deferrals.
- **Regression:** a genuine approve and a genuine deny-with-reason still resolve
  the pending action exactly as before (only a non-response new-intent defers);
  a quiet leaf run with no pending confirmation is byte-identical.

## 9. Out of scope / rejected / deferred

- **True concurrency (two live threads under one root)** — rejected in favor of
  one-thread defer-and-switch. The parallel-roots alternative (hold the parked
  tree, spawn a separate root) is viable on the engine but needs a
  multi-thread chat UI and inherits frozen-arg staleness; not pursued.
- **Frozen-action resurrection** (`deferred` chat status + flip back to
  `awaiting_confirmation`) — rejected: resume goes through the root, which
  re-delegates fresh (`find_or_spawn` can't re-reach the old child), so
  resurrection would need an out-of-band descendant-resume path and splits the
  root's narrative. Re-run-fresh is simpler and stale-aware.
- **`deferred` chat status** — dropped; `Task` carries all behavior,
  and a new value on the shared `Assistant::Chat::STATUSES` enum + check
  constraint earns nothing functional.
- **LLM-called `defer` tool** — impossible at defer time (blocked tree can't run
  the loop) and against the engine's deterministic-decision ethos.
- **Agent-facing task tool (Layer 3)** — a `RubyLLM` tool letting the model
  add/complete/reorder its own tasks (proactive planning). Deferred: it puts the
  control-flow-steering task list under LLM authorship (a new hallucination
  surface) and is a separate, larger feature that would sit *on top of* the
  deterministic `Task` model here, not replace it.
- **Persisting the active task (choice A)** — rejected for v1: the active task is
  the live turn and is derived, so a row-per-request (created then immediately
  `done` for the common no-defer case) buys uniformity we don't need. Only
  deferred tasks are stored.
- **Open-ended answer-vs-shift** (`response_to_prompt?`, pronoun/catalog
  recovery) — not ported; confirmations are always bounded Approve/Deny.
- **Explicit "drop this deferral" affordance** — YAGNI; deferrals clear on
  close/reset and are ignorable. Add if reminders prove annoying.
- **Reminder re-nag / expiry cadence** — one-shot for v1; tunable later.

## 10. Risks

| Risk | Mitigation |
|---|---|
| Cross-encoder misclassifies a real decision as new-intent | Recoverable, not lost — becomes a `Task` the reminder re-surfaces; UI Approve/Deny buttons carry clean values that hit the regex fast-path, bypassing the model. |
| `informers` model load/latency on every ambiguous parked reply | Only reached when a parked reply is neither affirmative nor leading-negative nor `RESET`; local, no API; safe-default on error → today's behavior. |
| Neutral stamp still nudges the model | Wording is a pure stand-down with no cause; verified by the "no busy-path replan" assertion (§8). Smoke-check per model family (mistral-small prompt sensitivity is known). |
| Ported detector drifts from `Assistant::` original | Copy is intentional and frozen; both are thin wrappers over the same pinned `informers` model. Divergence is acceptable (different domains). |
| Concurrent defer vs. resume race | Both peek the `run_at` fence at entry like `run`; a superseded dispatch writes nothing. |
