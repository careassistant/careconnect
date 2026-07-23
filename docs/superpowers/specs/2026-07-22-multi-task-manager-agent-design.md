# Multi-Task Assistant — Option X: `TaskManagerAgent` with Supervised Delegation

**Date:** 2026-07-22
**Status:** Draft (design exploration — sibling of the Option Y spec
`2026-07-22-multi-task-host-scheduler-design.md`; both supersede
`2026-07-22-react-defer-and-switch-design.md`, the narrow single-chat fix)
**Related:** `app/domains/re_act/ARCHITECTURE.md` (cascade, `AgentTool`, fence,
chat status state machine), `app/domains/re_act/agents/assistant_agent.rb`.

## 1. Problem

Same as Option Y §1: one AssistantAgent chat handles one task at a time; a new
request arriving on a parked chat is destroyed as a denial. The distinguishing
goal of **this** option is the *experience*: a single agent that **reasons about
your task set in natural language** — "I've queued Mark; you still have Neil's
session waiting on a confirmation — want me to start it now?" — rather than a
mechanical host-rendered list (Option Y).

## 2. Core idea

Introduce `ReAct::TaskManagerAgent` (LLM) as the **single root per account**. It
owns a small set of **task tools** and delegates the actual work to a **single
`AssistantAgent` sub-agent** — but via a new **supervised delegation** mode so a
worker's suspension does **not** freeze the manager. Each task is a supervised
AssistantAgent child chat; the manager juggles them.

```
TaskManagerAgent (root, LLM, one per account)
├── tools: start_task · resume_task · list_tasks · ask_user
└── supervised sub_agent: AssistantAgent  (spawns one child per task)
        child #A — parked awaiting_confirmation ("start Neil")   ← does NOT block the manager
        child #B — completed ("queue Mark")
```

## 3. The engine change — supervised delegation

This is the load-bearing addition, and the reason Option X is heavier than Y.

**Today** (cascade, ARCHITECTURE): a child's suspension is *not* an observation —
it bubbles up (`propagate_halt` → parent `blocked`), parking the whole tree. That
is correct for a normal delegation (the parent has nothing else to do) but fatal
for a manager that wants to keep juggling.

**New:** `sub_agent AssistantAgent, supervised: true` (a `Ports` flag on the
`AgentTool`). In supervised mode, `AgentTool#call` handling of a child
`Suspended` outcome changes:

| | Normal delegation (today) | Supervised delegation (new) |
|---|---|---|
| child completes | marshal result → observation | same |
| child **suspends** | `propagate_halt` → parent `blocked`, cascade to root | **marshal a `TaskParked` observation** — `"task ⟨handle⟩: awaiting_confirmation — ⟨prompt⟩"` — parent stays `running`; child stays parked in Postgres |
| child hard-fails | observation (parent replans) | same |

So a supervised suspension is delivered to the manager as **feedback it can act
on**, not an unfinished action that stalls the tree. The `handle` is the child
chat id. This is a genuine new capability in the cascade layer — a "detached /
supervised" delegation mode alongside the existing synchronous one.

**Resume** of a supervised child is a `resume_task(handle, response)` tool: it
routes `response` into the parked child (the `ApplyDecision` path) and runs it
one more span; the child either completes (→ observation) or parks again (→
another `TaskParked` observation). Idempotency and the child's own inner cascade
are unchanged.

**Invariants that must be preserved (the risk surface):**
- The `run_at` fence stays root-scoped; a supervised child parked under the
  manager resumes as a fresh dispatch on the manager's fence.
- `max_depth` grows by one level (manager → worker → booking/session/clerk):
  bump the manager's `policy.max_depth` accordingly.
- A supervised child parked in Postgres must be excluded from the manager's
  `blocked_outcome` tree-search (it is *not* a cascade), or the manager would
  still surface as blocked. This is the crux edit.

## 4. Task tools (the manager's surface)

- **`start_task(request:)`** — delegate `request` to the supervised AssistantAgent
  worker (spawns a child). Returns `{handle, outcome}` where outcome is
  `completed` (+ result) or `parked` (+ prompt).
- **`resume_task(handle:, response:)`** — feed a staff decision/answer into a
  parked task (§3). Returns the next outcome.
- **`list_tasks`** — read-only: the manager's child tasks and their statuses
  (from the tree / a `Task` mirror). Lets the manager narrate the set.
- **`ask_user`** — unchanged; how the manager relays a task's prompt to staff and
  gets a decision back.

The manager's prompt orchestrates these: treat each staff request as a task,
`start_task` it, and if it parks either relay via `ask_user` or set it aside and
handle the next request, tracking and narrating what is pending, resuming when
the staff answers.

## 5. Detection is still required (and this is a subtlety)

Option X does **not** escape the parked-prompt routing problem — it moves it up.
When the manager relays a task's confirmation via `ask_user`, the **manager**
parks `awaiting_input`. If the staff's next message is a *new request* rather than
the answer, we face the original coercion bug at the manager level. So the host
still needs the **ported `ResponseGate`** (Option Y §5) at the manager's
`ask_user` boundary: response-to-the-ask → answer; new-intent → deliver it to the
manager as a fresh turn (the manager then `start_task`s it). The manager's LLM
does the *task* orchestration; the host still does the *deterministic* answer-vs-
new-intent gate. Both layers are needed.

## 6. Persistence — `ReAct::Task` (mirror)

Optional but recommended: a `Task` mirror table (same shape as Option Y §4,
`task_chat = the supervised child`) so the host can render a task-list UI and
`list_tasks` has a stable source. The manager remains the *orchestrator*; the
mirror is read-model + UI, written by the supervised-delegation machinery, not by
the LLM (the LLM reads via `list_tasks`, never writes rows directly).

## 7. What you gain

- **Single root per account**; minimal host-shape change (still one engaged root
  to resolve).
- **Natural-language task narration** — the manager reasons about the whole set:
  proposes an order, reminds in its own words, batches ("both are for provider
  Alice — start them back to back?"). This is the entire point of Option X and
  the thing Option Y cannot do.
- Task state is a real tree of chats; resume preserves full worker context.

## 8. Costs / risks — the doubts, stated plainly

| Risk | Assessment |
|---|---|
| **Engine change to the cascade** | Supervised delegation touches the most invariant-laden layer (blocking, cascade, fence). Highest-risk edit in this codebase; needs its own careful spec + heavy cascade tests. |
| **LLM manages tasks (reliability)** | The manager can drop, duplicate, or confuse a task — a queued real customer silently lost is worse than any prompt bug. Option Y's deterministic scheduler cannot lose a task. |
| **Manager prompt fragility** | Multi-task orchestration is a hard prompt on top of the already-finicky AssistantAgent prompt; behavior is model-sensitive (cf. mistral prompt-sensitivity notes — the manager would need a strong model, and even then needs a live eval sheet). |
| **Detection still required** (§5) | X inherits Y's answer-vs-new-intent gate *and* adds the engine change — so X is a **superset** of Y's work, not a replacement for it. |
| **2× LLM turns + depth** | Every action pays manager + worker turns; `max_depth` grows; latency and token cost rise. |
| **Confirmation relay hop** | Staff confirmations now travel manager → worker; the manager must faithfully relay and route the decision back — one more place for the LLM to mis-handle. |

## 9. Relationship to Option Y

X is Y **plus** an LLM orchestration layer **plus** a cascade engine change. If X
is chosen, build Y's deterministic answer-vs-new-intent gate first (it is needed
either way, §5), then add supervised delegation, then the `TaskManagerAgent` and
its prompt+eval. If the natural-language "manager that talks about your tasks" is
not worth the reliability and engine-risk cost, Y delivers the multi-task
capability without any of it.

## 10. Testing

- Supervised delegation (engine): child suspends → manager receives `TaskParked`
  observation and stays `running`; manager starts a second task while the first
  is parked; `resume_task` advances a parked child to completion; fence/depth
  invariants hold; a supervised parked child is excluded from `blocked_outcome`.
- Manager behavior (live/VCR eval): a sheet of multi-task scenarios (start-park-
  switch-resume, relay-a-confirmation, remind, batch) — measured, not assumed,
  per the model chosen.
- Host gate (§5): new-intent while the manager awaits input → new task, not a
  mangled answer.
- Reliability probe: adversarial sequences that tempt the manager to drop a
  parked task; assert none are lost.
