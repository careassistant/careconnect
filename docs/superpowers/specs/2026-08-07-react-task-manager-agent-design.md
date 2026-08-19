# ReAct Task Manager Agent — Narrating Multi-Task Routing Without Touching the Engine

**Date:** 2026-08-07
**Status:** Draft — approved design, not yet implemented
**Supersedes nothing; sits alongside** `app/domains/re_act/services/task_scheduler.rb`
(Option Y, live in production) and revises the approach (not the goal) of
`docs/superpowers/specs/2026-07-22-multi-task-manager-agent-design.md` (Option X,
never built).
**Related:** `app/domains/re_act/ARCHITECTURE.md` (cascade, `AgentTool`,
`RunAgent`, fence, `Chat::IN_FLIGHT`, the existing "Multi-task host scheduler"
section), `app/domains/re_act/agents/assistant_agent.rb`,
`app/domains/re_act/jobs/chat_job.rb`.

## 1. Problem and prior art

`ReAct::ChatJob` + `ReAct::TaskScheduler` (Option Y, shipped 2026-07-22, PR #197)
already solve "staff member juggles several requests at once": each task is an
independent `AssistantAgent` root chat; a deterministic host scheduler (regex
fast-paths + `Infrastructure::ResponseGate`, no LLM) decides per incoming
message whether it answers the focused parked task or starts a new one. It
works, and it is **not being replaced** — `ChatJob` and `AssistantAgent` are
untouched by this spec.

What Option Y cannot do: narrate the task set in natural language. It renders
a mechanical list and a canned reminder string
(`ChatJob#reminder_for`) — no agent reasons about "you have two pending
requests for the same provider, want me to batch them?" in its own words.
Option X (2026-07-22, never built) proposed an LLM `TaskManagerAgent` for
exactly this, but assumed task-chats would be **children** of the manager via
the `sub_agent`/`AgentTool` delegation mechanism, which meant it needed a new
"supervised delegation" mode in the cascade engine — the highest-risk edit
surface in this codebase, never attempted.

This spec builds the same experience Option X wanted, without that engine
change.

## 2. The key move: task-chats stay independent roots

`RunAgent#call` takes a bare `chat:` and derives its fence from `chat.root.id`
(`run_agent.rb:36`); `ReAct.run`/`ReAct.spawn` (`re_act.rb`) already operate on
any root chat, not "the one engaged chat." `TaskScheduler` already exploits
this: every task is a genuine `AssistantAgent` root (`parent_id: nil`).

Option X's engine-change requirement came entirely from routing task-chats
through `sub_agent`/`AgentTool` instead. `AgentTool#find_or_spawn`'s
`ensure_sequential!` (`agent_tool.rb:143`) raises `ConcurrentDelegation` the
moment a parent has any sub-chat in `Chat::IN_FLIGHT`
(`pending running blocked awaiting_confirmation awaiting_input paused` —
`chat.rb:14`) — so a manager using real `sub_agent` delegation could never
start a second task while a first sat parked, which is the entire point of
"juggling." Fixing that was Option X's "crux edit."

**This design skips `sub_agent`/`AgentTool` for task-chats entirely.** The new
manager's tools call `ReAct.spawn`/`ReAct.run` directly — the exact same
primitives `TaskScheduler` already uses — against independent
`AssistantAgent` roots. `AgentTool`, `ensure_sequential!`, and
`RubyLLMToolAdapter#propagate_halt` never see these chats. **Zero engine
changes.** `AssistantAgent` is reused completely unmodified — a task-chat here
*is* an ordinary `AssistantAgent` root, run exactly the way `ChatJob` runs one
today.

## 3. Architecture

```
ReAct::TaskManagerJob (new — parallel to ChatJob, does not replace it)
  └── finds-or-spawns ONE ReAct::TaskManagerAgent root chat per account
        (persistent — one continuous conversation, like AssistantAgent's
        chat was before Option Y forked it into per-task roots)
        tools: start_task · resume_task · list_tasks
        (no sub_agent, no confirmable/elicitation tools on the manager itself)
              │
              ├─ start_task/resume_task call ReAct.spawn/ReAct.run directly
              │    against independent AssistantAgent root chats (unmodified)
              └─ tracked via the existing ReAct::Task model (see §6)
```

The manager's own tools are never `confirmable?` and never elicitation tools,
so `SuspendingGate` never fires on the manager's chat — every manager turn
ends in an ordinary `FinalAnswer`. The manager "remembers" pending tasks the
way a person would: its own prior turns are still in its chat history, plus
`list_tasks` for live ground truth on each new turn. This makes
`ReAct::TaskManagerJob` much thinner than `ChatJob`: no reset/resume regex, no
suspension-reply branching — find-or-spawn the root, call
`ReAct.run(chat:, run_at:, message:)`, return `envelope[:message]`.

## 4. The three tools

All three are `Domain::Ports::Tool` subclasses (contract: `Success(String)` →
observation, `Failure[:tool_error, msg]` → error observation — same contract
`Tools::Query` already follows). None are `delegation?`, `confirmable?`, or
`elicitation?` — plain read/write tools, so nothing about them touches the
gate or the cascade.

### `start_task(request:)`

```
chat = ReAct.spawn(AssistantAgent, goal: StartTask::GOAL, account: context.chat.account)
# StartTask::GOAL is a new constant with the same static, open-ended text as
# ChatJob::ASSISTANT_GOAL — not a cross-reference to it, since the two jobs
# are independent and neither should depend on the other's constants.
envelope = ReAct.run(chat:, run_at: context.run_at, message: request)
task = ReAct::Task.create!(account_id: account.id, root_chat: chat,
                            status: <mapped from envelope>, label: request.truncate(80))
Success("task ##{task.id}: #{envelope[:status]} — #{envelope[:message] || envelope[:options]}")
```

Because this returns a plain string, `RubyLLMToolAdapter#finalize_outcome`
(`ruby_llm_tool_adapter.rb:188`) takes the `Success(payload)` branch —
`success_halt` — never the `Success(Suspended)` branch that would propagate a
block upward. The manager's chat is completely unaffected by whatever status
the spawned task-chat ends up in.

### `resume_task(handle:, response:)`

Looks up `ReAct::Task` by id **scoped to `context.chat.account`** — never
trust a cross-account handle from the LLM; a lookup miss or wrong-account hit
is a `Failure[:tool_error, ...]`, not a crash. Loads `task.root_chat`. This is
the "deterministic scheduler wrapped in a tool" piece: if that chat is
`awaiting_confirmation`, `response` is normalized through the **same anchored
regex** `ChatJob::AFFIRMATIVE` / `TaskScheduler::NEGATIVE` already use
(`chat_job.rb:19`, `task_scheduler.rb:17-23`) into `"approve"`/`"deny"` before
calling `ReAct.run` — mirroring `ChatJob#normalize_decision` exactly, ported
rather than reinvented. An `awaiting_input` chat passes `response` through
untouched (free text, same as today). Updates the `Task` row's status from the
resulting envelope, same mapping `TaskScheduler#record_outcome` already uses.

### `list_tasks` (read-only)

For every `ReAct::Task.for_account(account).open` row, returns
`{handle: task.id, label:, status:, pending_prompt:, matches_current_message:}`.
`matches_current_message` is computed by running the manager chat's own
current turn's message through the **same ported**
`Infrastructure::ResponseGate.response_to_options?` that `TaskScheduler#answers?`
already calls against that task's pending options — not a new detector, the
identical one already proven in production. This is the manager's "grounding
truth" call: its role prompt instructs it to call `list_tasks` whenever a
staff reply could plausibly be answering something pending, rather than
guessing from memory alone.

## 5. Confirmation/elicitation relay — how staff actually sees a pending prompt

The manager never suspends itself. When `start_task`/`resume_task` returns a
`parked` observation, the manager's own turn still completes normally — its
`FinalAnswer` is prose that relays the pending prompt and its options
("Alice is busy — start with Dana instead?"). The staff member's next message
is an ordinary new turn on the manager's own (never-parked) chat; the manager
calls `list_tasks`, sees `matches_current_message: true` against the task
whose prompt it just relayed, and calls `resume_task` with that handle. This
is the residual reliability gap accepted in §8 below — the classification is
deterministic, but *deciding to call `resume_task` with the right handle* is
still the manager LLM's judgment, informed by the hint rather than replaced by
it.

## 6. Persistence — reuse `ReAct::Task` as-is

No new model or migration. `start_task`/`resume_task` read and write the
existing `ReAct::Task` (`app/domains/re_act/models/task.rb`) exactly as
`TaskScheduler` does — same `for_account`/`open` scopes, same status mapping.

**Accepted risk:** `ReAct::Task.for_account`/`.open` scope only by
`account_id`, so if the same account ever has task-chats live under *both*
`ChatJob`'s `TaskScheduler` and this manager at once, `TaskScheduler#open_tasks`
would see the manager's task-chats too (and vice versa) — there is no
discriminator column separating the two systems' rows. In practice this can't
happen yet: this spec explicitly does not wire `Assistant::ChatChannel` to the
new job (§7), so nothing outside a spec/console session can create rows via
both paths for the same account today. If a later spec wires the new job into
the live channel, revisit this — most likely by adding a nullable
`managed_by` discriminator to `ReAct::Task` at that point, not before.

## 7. Out of scope for this spec

- `Assistant::ChatChannel` wiring — this is a standalone job/agent, exercised
  via specs and (optionally) a console harness. `ChatJob` remains the sole
  live production path; nothing here is reachable from the frontend yet.
- Reset-all-tasks, broadcasting, reply-extras, charts, reminders — all
  `ChatJob`-specific host/UI concerns that don't apply to a job with no
  channel to broadcast to.
- Any change to `AssistantAgent`, `ChatJob`, or `TaskScheduler` — all three
  are reused completely as-is.

## 8. Costs / risks, stated plainly

| Risk | Assessment |
|---|---|
| Manager mis-calls `resume_task`/`start_task` | Narrowed but not eliminated by `list_tasks`' deterministic hint (§5) — this is the trade you get for LLM-composed narration over Option Y's fully mechanical routing. Needs a live eval sheet (see §9) before any production wiring. |
| `ReAct::Task` row cross-talk (§6) | Accepted for now because nothing can exercise both paths for one account yet; must be revisited before this is wired to the live channel. |
| Manager prompt fragility | A fresh prompt on a model that's never been measured for this task shape (cf. project memory "mistral-small-prompt-sensitivity" — routing/elicitation behavior is model-sensitive). Needs its own live comparison before picking a model, same rigor `AssistantAgent`'s root model got. |
| `resume_task`'s affirmative-regex normalization only covers confirmations | An `awaiting_input` task's free-text answer has no equivalent normalization need (pass-through is correct), but a task parked for a reason `TaskScheduler`'s regexes don't anticipate (none currently known) would fall through incorrectly — same exposure `TaskScheduler` already has today, not a new one. |

## 9. Testing

- Tool unit specs: `start_task` spawns a real `AssistantAgent` root and
  returns a plain string observation (never a raw `Suspended`) regardless of
  whether the spawned chat completes or parks; `resume_task` correctly
  normalizes an affirmative/negative reply only when the target chat is
  `awaiting_confirmation`, passes through untouched for `awaiting_input`, and
  fails cleanly on an unknown or wrong-account handle; `list_tasks`'
  `matches_current_message` agrees with `TaskScheduler#answers?` given the
  same inputs (shared fixture cases).
- Engine-untouched regression: a existing `AgentTool`/cascade/`TaskScheduler`
  spec suite passes unmodified — this spec's tools never call `sub_agent`
  machinery, so nothing here should be able to affect it.
- Manager behavior (live/VCR eval): start-two-park-one-resume-the-other,
  relay-then-resume-a-confirmation, `list_tasks`-grounded disambiguation when
  two tasks are parked at once — measured per §8's model-fragility note, not
  assumed.
- Independence: two task-chats spawned by the manager in the same turn (or
  across turns) never interact with each other's state — same independence
  property `TaskScheduler`'s own test suite already asserts, re-verified here
  because it's a new call path into the same primitives.

## 10. Appendix: flow diagram

Two turns of the same conversation: turn 1 starts a task that parks
(§4 `start_task`, §5 relay); turn 2 grounds against `list_tasks` and resumes it
(§4 `resume_task`, `list_tasks`). Both turns run through the same
`ReAct::TaskManagerJob` → `TaskManagerAgent` path; nothing here touches
`AgentTool`/`sub_agent` (§2).

```mermaid
%%{init: {'theme': 'dark', 'themeVariables': {
  'noteBkgColor': '#334155', 'noteTextColor': '#f1f5f9', 'noteBorderColor': '#64748b',
  'actorBkg': '#1e293b', 'actorTextColor': '#f1f5f9', 'actorBorder': '#64748b',
  'signalColor': '#e2e8f0', 'signalTextColor': '#f1f5f9',
  'labelBoxBkgColor': '#1e293b', 'labelBoxBorderColor': '#64748b', 'labelTextColor': '#f1f5f9',
  'activationBkgColor': '#334155', 'activationBorderColor': '#64748b'
}}}%%
sequenceDiagram
    participant Staff
    participant Job as ReAct::TaskManagerJob
    participant Mgr as TaskManagerAgent<br/>(persistent root chat)
    participant Tool as start_task / resume_task / list_tasks
    participant Task as ReAct::Task (persistence)
    participant AA as AssistantAgent<br/>(independent root chat)

    rect rgb(30, 41, 59)
    note over Staff,AA: Turn 1 — start a task, it parks
    Staff->>Job: message: "book Alice for a haircut at 3pm"
    Job->>Mgr: ReAct.run(chat:, message:)
    Mgr->>Tool: start_task(request:)
    Tool->>AA: ReAct.spawn(AssistantAgent, goal: StartTask::GOAL)
    Tool->>AA: ReAct.run(chat:, message: request)
    AA-->>Tool: envelope (status: awaiting_confirmation, message/options)
    Tool->>Task: create!(root_chat:, status:, label:)
    Tool-->>Mgr: Success("task #12: awaiting_confirmation — Alice is busy, start with Dana instead?")
    Mgr-->>Job: FinalAnswer (prose relaying the pending prompt)
    Job-->>Staff: "Alice's 3pm is booked — but she's busy right now, want Dana instead?"
    end

    rect rgb(20, 46, 38)
    note over Staff,AA: Turn 2 — staff replies, manager grounds and resumes
    Staff->>Job: message: "yes"
    Job->>Mgr: ReAct.run(chat:, message: "yes")
    Mgr->>Tool: list_tasks()
    Tool->>Task: for_account(account).open
    Task-->>Tool: [task #12: awaiting_confirmation, pending_prompt: "...Dana instead?"]
    Tool-->>Mgr: [{handle: 12, matches_current_message: true, ...}]
    Mgr->>Tool: resume_task(handle: 12, response: "yes")
    Tool->>Tool: normalize via ChatJob::AFFIRMATIVE → "approve"
    Tool->>AA: ReAct.run(task.root_chat, message: "approve")
    AA-->>Tool: envelope (status: completed)
    Tool->>Task: update status from envelope
    Tool-->>Mgr: Success("task #12: completed — Dana booked for 3pm")
    Mgr-->>Job: FinalAnswer
    Job-->>Staff: "Dana's booked for 3pm."
    end
```

Note what never appears above: `AgentTool`, `ensure_sequential!`, or
`SuspendingGate` on the manager's own chat — every manager-side arrow is a
plain tool call/return (§4), and the manager's `FinalAnswer` is the only thing
that ever reaches `Job`/`Staff` directly. All suspension/parking happens
one hop away, inside the independent `AssistantAgent` chat.
