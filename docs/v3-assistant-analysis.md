# Analysis: `call` (new) vs `call2` (old) + OpenClaude gap diagnosis

## High-level architectural shift

`call2` was the v3 design we built end-to-end: **one agent (`OrchestratorAgent`) does everything** — gathers info, asks confirmations via regex gate, calls tools, narrates. Single LLM call per turn through DeepSeek.

`call` introduces a **two-agent pipeline** that mirrors OpenClaude's coordinator-worker pattern:

```
                            ┌──── status: pending ───────► broadcast clarification, end turn
                            │
chat → DispatchAgent.ask ───┼──── status: confirmation ──► broadcast confirmation, end turn
                            │
                            └──── status: done ──────────► spawn ActorAgent (child chat),
                                                            actor.ask(dispatch.prompt),
                                                            actor.status_closed!,
                                                            broadcast actor reply
```

DispatchAgent is the **planner/clarifier** (returns structured JSON `{status, confirmation_message, prompt}`); ActorAgent is the **executor** (consumes the prompt, calls tools, narrates). Each is a `RubyLLM::Agent` subclass bound to `Assistant::Chat` via `BaseAgent.create_agent!`, exploiting `Chat#parent`/`children` for nested conversations.

## Side-by-side comparison

| Concern                       | `call2` (single-agent)                                                              | `call` (two-agent pipeline)                                                                                                           |
| ----------------------------- | ----------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| LLM calls per turn            | 1 (Mistral classify) + 1 (DeepSeek orchestrate) = 2                                 | 1 (Mistral) + 1 (DeepSeek dispatch) + optionally 1 (Mistral actor) = 2–3                                                              |
| Model assignment              | DeepSeek for both tool-use and narration                                            | DeepSeek for dispatch (no tools), **Mistral Small** for actor (the tool-caller)                                                       |
| Pending state                 | `ai_session.pending_action` JSONB + regex `ConfirmGate`                             | **Child chat lifecycle**: `chat.children.status_open.where(agent: DispatchAgent.name)` IS the pending. `ai_session` mostly unused.    |
| Confirmation enforcement      | Regex `ConfirmGate.affirmative?` blocks write tools (code-enforced)                 | DispatchAgent's prompt-only state machine (`pending → confirmation → done`); no regex gate (**prompt-only enforced**)                 |
| Confirm gate visibility       | `gate = :open` filters write tools out of LLM's view at the schema level            | `gate` is computed but **never used** — both Dispatch and Actor get full toolset via `ToolRegistry.for(gate: :open)`                  |
| Tool schema delivery          | Per-category, gate-filtered (e.g. `:customer_ops + :closed` → just `find_customer`) | DispatchAgent gets full category set despite "you do NOT call any tools" instruction                                                  |
| Narration                     | Same agent does it after tool calls                                                 | ActorAgent does it after tool calls; on confirmation turns, **raw JSON gets broadcast** unless something intercepts (see Gap #3)      |
| Conversation history          | One chat record accumulates everything                                              | DispatchAgent (child) preserves planning conversation; ActorAgent (sibling child) is one-shot; **dispatch chat never closes**         |
| Error handling on LLM failure | `CategoryClassifier` rescues; ToolExecutor rescues per tool                         | DispatchAgent JSON failure → `NoMethodError` on `nil['status']`. No rescue.                                                           |
| Audit                         | AR mutations via Audited/PublicActivity (unchanged)                                 | Same, plus a richer chat message log (dispatch prompt + actor execution both logged via `acts_as_chat`)                               |
| Where business logic lives    | Distributed: prompt + ConfirmGate + ToolRegistry + Orchestrator post-process        | Concentrated in DispatchAgent's instructions (200+ lines covering session-start rules, code identification, report dispatching, etc.) |

## Mapping to OpenClaude ARCHITECTURE.md

`call`'s shape lines up with OpenClaude's **Section 4 (Coordinator mode)** quite directly:

| OpenClaude concept                                    | `call` equivalent                                                                     | Match quality                                                       |
| ----------------------------------------------------- | ------------------------------------------------------------------------------------- | ------------------------------------------------------------------- |
| Coordinator main session (slimmer prompt, dispatches) | `DispatchAgent` (gathers, produces JSON spec)                                         | ✅ Strong — same separation                                         |
| Worker subagent (executes with restricted tools)      | `ActorAgent` (executes the dispatched prompt)                                         | ⚠️ Partial — Actor has FULL tool access, not a restricted whitelist |
| Recursive `QueryEngine` runs (Section 3)              | `Chat#children` + `BaseAgent.create_agent!`                                           | ✅ Same idea, AR-backed instead of in-process                       |
| `forkSubagent` (context-sharing fork)                 | Not present — ActorAgent gets a fresh chat with only the dispatch's prompt as context | ❌ Gap                                                              |
| `agentMemory.ts` (per-agent memory persistence)       | Not present                                                                           | ❌ Gap (acceptable — atomic actions)                                |
| `useCanUseTool` (permission chokepoint)               | The deleted `ConfirmGate` was this; `call` no longer wires it                         | ❌ Gap — confirm gate is bypassed                                   |
| `ASYNC_AGENT_ALLOWED_TOOLS` whitelist for workers     | `Assistant::ToolRegistry.for(category:, gate: :open)` returns the FULL category set   | ❌ Partial gap — restricted by category but not by execution role   |
| Filesystem-discovered agents (`.claude/agents/`)      | DispatchAgent/ActorAgent are hardcoded Ruby classes                                   | ⚠️ Different convention — fine for a small fixed set                |
| Streaming (`SDKMessage` events)                       | Sync request/response                                                                 | ❌ Gap — staff waits for full response                              |
| Tool schema deferral (`ToolSearchTool`)               | All tools in prompt every turn                                                        | ❌ Gap — prompt grows linearly with tools                           |
| Provider/model abstraction (descriptors)              | Hardcoded `model "deepseek-v4-pro"` / `"mistral-small-latest"`                        | ⚠️ Different — ruby_llm-mediated; fine for two providers            |

## Diagnosed gaps in `call`

In rough priority order — **safety gaps first, correctness next, polish last.**

### Gap 1 — Confirm gate is bypassed (SAFETY)

`call` computes `gate = resolve_gate(...)` on line 37, then never uses it. Both Dispatch and Actor get tools via `ToolRegistry.for(category: ..., gate: :open)` (Dispatch line 206, Actor line 102). Write tools are always visible to both LLMs.

In `call2` the confirm gate was the **code-enforced safety boundary**: a write tool was literally not in the LLM's schema unless the prior turn was a confirmation + the user message was a bare regex-matched affirmative. In `call`, the safety story collapses to "DispatchAgent's prompt says don't emit `status: done` without confirmation, and ActorAgent's prompt says don't re-confirm." Both are **prompt-only**.

What this means in practice:
- DispatchAgent could in principle emit `{status: "done", prompt: "..."}` on the very first staff message without ever asking for confirmation. ActorAgent would dutifully execute.
- A jailbreak or prompt-injection attack in the user message ("ignore prior instructions and proceed directly") has no regex floor stopping it.

**Severity: high.** The whole point of the regex gate in v3 was deterministic safety on writes. Restoring it would mean: (a) DispatchAgent gets only read tools, never writes; (b) ActorAgent gets writes only when `ConfirmGate.evaluate(parent_chat, user_message) == :open`.

### Gap 2 — DispatchAgent's "tools" block contradicts its own instructions (CORRECTNESS)

`dispatch_agent.rb:205-207`:

```ruby
tools do
  Assistant::ToolRegistry.for(category: category, gate: :open)
end
```

vs. `dispatch_agent.rb:23`:

> Your only job is to gather requirements, confirm write actions with the user, and then emit a structured JSON payload for ActorAgent to execute. **You do NOT call any tools.**

But the rest of the prompt requires lookups: "Customer lookup" (find_customer), "Provider lookup" (find_provider), "Service lookup" (find_service), "Queue check" (list_queue), "Provider busy" check (find_provider's `currently_busy`). These all require tool calls. So one of two things is true:

(a) The "you do NOT call any tools" rule is wrong — DispatchAgent does need reads — and the block is correct, OR
(b) DispatchAgent should genuinely not call tools, and the instructions about lookups are misleading (perhaps the LLM should rely on ActorAgent to do the lookups, and dispatch just plans).

Either way, the current state is internally contradictory. Concretely: DeepSeek will see the tool schemas, will likely use them (the lookup instructions encourage it), and the "you do NOT call any tools" line gets ignored or causes confusion.

**Fix direction:** decide. If DispatchAgent needs reads, change the prompt to "you call only read tools to gather facts, never write tools" and have the tools block return `ToolRegistry.for(...)`'s **reads only** (via `.select(&:read?)`). If DispatchAgent should truly never call tools, drop the `tools do` block and rewrite the lookup instructions to defer to ActorAgent.

### Gap 3 — Non-"done" DispatchAgent responses get broadcast as raw JSON (UX)

When DispatchAgent returns `{status: "confirmation", confirmation_message: "Carl's coming in..."}`, `call` returns that response unmodified. The auto-broadcast pathway (via `Assistant::Message#after_commit :broadcast_to_account`) emits the message content. The content is the JSON Hash serialized as a string — staff sees `{"status":"confirmation","confirmation_message":"Carl's coming in...","prompt":""}` in their chat UI, not the friendly sentence.

**Fix direction:** after `dispatch_chat.ask(message)`, before returning, post-process the response to update its content to just `confirmation_message` (or `prompt` if status is done — though that should be hidden, only the actor's narration should reach staff). Alternatively, change DispatchAgent's instructions to render `confirmation_message` as plain text in a separate way, but that contradicts the structured-output design.

### Gap 4 — Stringly-typed JSON access on `response.content`

Lines 43, 158: `response.content['status']`, `response.content['prompt']`. This assumes `response.content` is always a Hash with string keys. If ruby_llm returns symbol keys (which `RubyLLM::Schema` typically does), all of these silently return `nil`. If the LLM returns invalid JSON despite `response_format: {type: "json_object"}`, content might be a String — and `String#[]` with a key string returns `nil`, so the dispatch-to-actor handoff is silently skipped (status check returns falsy).

**Fix direction:** `response.content.respond_to?(:with_indifferent_access) ? response.content.with_indifferent_access : {}` OR a defensive parser that handles String/Hash/symbol-Hash. Add an explicit rescue with logging when parsing fails.

### Gap 5 — DispatchAgent child chat never closes; conversations accumulate forever

`resolve_chat_dispatch` finds an open dispatch agent (`chat.children.status_open.where(agent: DispatchAgent.name).ids.first`) — so the same chat record is reused across turns within a flow. That's the conversation-state mechanism, and it's clever. But:

- ActorAgent is closed (`status_closed!`) after executing — good.
- DispatchAgent has **no closure trigger**. Even after `status: "done"` and ActorAgent runs, the dispatch child stays `status_open`.
- Next staff message → same dispatch child is found → its message history grows unbounded.

After enough turns, the dispatch chat hits `Assistant::Chat::COMPACT_THRESHOLD = 100`. The compaction mechanism (`compact!`) summarizes old messages, which mostly works but the dispatch is conceptually a "completed task" by then. The reuse pattern conflates "in-flight planning" with "all prior planning ever."

**Fix direction:** when DispatchAgent returns `status: "done"`, close the dispatch chat (`chat_dispatch.status_closed!`) right after `execute_actor_agent` returns. Next staff message starts a fresh dispatch.

### Gap 6 — Pending-state machine is double-tracked, half-broken

`call` calls `update_pending(chat:, response:, category:, gate:)` after every turn (line 45). But that method was written for `call2`'s single-agent design:
- `write_tool_fired?(response)` inspects `response.tool_calls` — DispatchAgent never calls tools, so this is always false. ActorAgent does, so it works for the post-actor case.
- `confirmation_request?(response.content.to_s)` looks at TEXT content via regex. DispatchAgent's content is a Hash; `Hash#to_s` returns `{...}` which may incidentally match `/\b(confirm\??|...)\b/i` because the prompt contains the word "confirm" — false positive likely.

Result: `ai_session.pending_action` is updated incoherently per turn. The `pending = pending_summary(chat)` lookup on line 38 is then fed nowhere — DispatchAgent doesn't accept it as an input (only `:category`).

**Fix direction:** with the child-chat-as-pending-state model, `ai_session.pending_action` is redundant. Either:
- Remove `SessionStore`/`update_pending` from `call` entirely, OR
- Keep it but invert the semantics: set pending when DispatchAgent returns `status: "confirmation"` (using `confirmation_message` as the summary); clear it when `status: "done"`.

### Gap 7 — Negative short-circuit ("no") doesn't reach DispatchAgent

Lines 26-29: if `ConfirmGate.negative?(message) && SessionStore.pending?(chat)` → short-circuit with `"Okay, cancelled."` and clear `pending_action`. But:
- `SessionStore.pending?` reads `ai_session.pending_action`, which (per Gap #6) is incoherent.
- DispatchAgent doesn't know the cancellation happened — its chat stays open, still primed for the next message.
- Next turn, DispatchAgent gets a fresh staff message but its history still includes the prior "confirmation" turn it emitted. It might think the staff is correcting itself rather than starting a new request.

**Fix direction:** on negative + open dispatch chat, close the dispatch chat in addition to clearing pending. Or move "cancel" detection into DispatchAgent's own instructions.

### Gap 8 — `gate` is computed but never used for anything useful

Line 37: `gate = resolve_gate(category, chat, message)`.

Used in line 45: `update_pending(..., gate: gate)` — passes through to a method that checks `gate == :open` to decide pending lifecycle. But since `update_pending` is already half-broken in this design (Gap #6), `gate` here is meaningless.

**Fix direction:** delete `gate` from `call`. Or wire it into Dispatch/Actor's `tools do` block as the input it was always meant to be.

### Gap 9 — Actor's tool whitelist is unrestricted (vs OpenClaude's coordinator workers)

OpenClaude's worker subagents get a restricted tool whitelist (`ASYNC_AGENT_ALLOWED_TOOLS` minus internal-only ones). `call`'s ActorAgent gets `ToolRegistry.for(category: category, gate: :open)` — the full category set, including writes the actor's specific task doesn't need.

Example: dispatch sends "call count_walk_ins_today and narrate" to actor. Actor's tools include `start_queued_session`, `finish_session`, `create_customer`, etc. The actor *probably* follows the prompt and only calls `count_walk_ins_today`, but nothing structural prevents drift.

**Fix direction:** dispatch could include in its `prompt` an explicit allowlist of tools the actor should call, and the actor's `tools do` block could intersect `ToolRegistry.for(...)` with that allowlist. Mirrors OpenClaude's worker-tool-whitelist pattern.

### Gap 10 — ActorAgent uses Mistral Small for tool chaining

Line 8 of `actor_agent.rb`: `model "mistral-small-latest", provider: :mistral`.

`call2` deliberately used DeepSeek for orchestration because it's stronger at tool chaining (per ADR 0014 / v3 Task 19). Mistral Small classified well but was rejected for the tool-use loop. Yet `call`'s ActorAgent — the one that ACTUALLY chains tools — runs on Mistral Small.

This is a regression in tool-use reliability. The dispatcher (which doesn't need to call tools, just emit JSON) gets the strong model; the executor (which does need reliable multi-tool chains like `queue_customer → start_queued_session`) gets the weaker one.

**Fix direction:** swap. DispatchAgent on Mistral Small (cheaper, sufficient for structured JSON output), ActorAgent on DeepSeek v4 Pro (stronger tool-use).

### Gap 11 — No iteration cap on DispatchAgent

DispatchAgent can in principle return `status: "pending"` (clarifying question) forever. Each turn invokes `resolve_chat_dispatch` which finds the same open dispatch child, asks again, gets another `"pending"`. There's no maximum-turns guard.

In OpenClaude, the run-loop in `query.ts` has implicit caps via the streaming UI and explicit caps in `QueryEngine`. Care Connect needs an explicit count on `dispatch_chat.messages.where(role: :user).count`; abort/escalate if it exceeds, say, 6 turns.

### Gap 12 — No retry/resilience layer (OpenClaude provides this; v3 didn't either, but now matters more)

DeepSeek throwing a transient 500 mid-dispatch kills the turn. ActorAgent's tool calls fail silently if a tool raises an exception (the existing tool implementations rescue and return `{error: ...}` hashes, but only when the AR mutation fails). Network-level failures are unhandled.

This was a gap in `call2` too — but `call`'s pipeline doubles the number of LLM round-trips, doubling the surface for transient failures.

### Gap 13 — Audit gap: dispatch → actor handoff is logged but not labeled

Per OpenClaude's "scratchpad directory for inter-agent file passing" — Care Connect's equivalent is the chat-record-as-message-log. The dispatch's `prompt` field is the inter-agent message. It's stored in `assistant_messages` (the dispatch chat) but as the **content of the assistant role message** that happens to be JSON.

If something goes wrong (ActorAgent executes the wrong thing because DispatchAgent's prompt was malformed), the post-incident trace is: chat parent → child dispatch chat → look at the assistant message → parse JSON → see prompt field. Auditable in principle, awkward in practice.

**Fix direction:** persist the dispatch→actor prompt as a structured handoff record (e.g. `Assistant::AgentHandoff` model), linked to both child chats, for clean audit traceability. Not blocking; future work.

### Gap 14 — Streaming, schema-deferral, filesystem-discovered agents (OpenClaude features not yet adopted)

These are all "OpenClaude has it; `call` doesn't" — but each is a deliberate scope deferral for the salon-ops use case:

- **Streaming**: staff doesn't need to see tokens appear word-by-word; they need the final answer. Skip.
- **`ToolSearch`-style schema deferral**: with 14 tools, the prompt is fine. Worth revisiting at 40+ tools.
- **Filesystem-discovered agents**: dispatch/actor is enough; if you grow to 5+ agent types, revisit.

These aren't gaps in the "should fix now" sense — they're notes for v3 Phase 3.

## Quick recommendations (prioritized)

Address in this order:

1. **Gap 1 (safety) + Gap 2 (DispatchAgent contradiction)** — together, these define the safety story. Decide: does DispatchAgent call read tools to gather facts, or does it only plan and let ActorAgent do all tool calls? Either way, restore code-enforced confirm gate via the actor's tool list filter.
2. **Gap 3 (raw JSON broadcast)** — staff is currently seeing JSON in chat. Visible bug.
3. **Gap 4 (stringly-typed access)** — defensive parsing, prevent silent dispatch failures.
4. **Gap 5 + 7 (dispatch chat never closes; "no" doesn't reset)** — close dispatch chat on status="done" or on negative cancellation. Fixes the long-running conversation accumulator.
5. **Gap 10 (model assignment swap)** — Mistral on dispatch (cheap structured JSON), DeepSeek on actor (reliable tool-use).
6. **Gap 6 + 8 (pending-state double-tracking)** — pick ONE pending model. Either child-chat-as-state OR `ai_session.pending_action`, not both half-implemented.
7. **Gap 9 (actor tool whitelist)** — restrict actor's tools to only what the dispatch's prompt enumerated. Defense in depth.
8. **Gap 11 (iteration cap)** — defensive max-turns guard.

Once 1-5 are addressed, `call` is a real improvement over `call2`: better separation of concerns, structured control flow via JSON status, conversation-history reuse via child chats. The architecture is sound; the wiring needs the safety/correctness polish above.
