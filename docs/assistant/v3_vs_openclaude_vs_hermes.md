# Assistant v3 vs. OpenClaude vs. Hermes — Architecture Comparison

> Status: **Reference**
> Sources:
> - [`docs/assistant/architecture_v3.md`](./architecture_v3.md) — Care Connect Assistant v3
> - [`docs/OPEN_CLAUDE_ARCHITECTURE.md`](../OPEN_CLAUDE_ARCHITECTURE.md) — OpenClaude (Claude Code-compatible terminal agent)
> - [`docs/HERMES_AGENT_ARCHITECTURE.md`](../HERMES_AGENT_ARCHITECTURE.md) — Hermes Agent (Nous Research)

This document positions Assistant v3 against two reference agent runtimes — OpenClaude (a Claude Code clone) and Hermes (Nous Research's self-improving agent) — to clarify which design decisions are domain-driven, which are industry-standard, and which are deliberate departures.

---

## 1. TL;DR matrix

| Dimension | **Assistant v3** | **OpenClaude** | **Hermes** |
|---|---|---|---|
| **Purpose** | Salon/spa staff ops chat (writes to a real business DB) | General-purpose coding agent in a terminal | General-purpose self-improving agent (chat, IDE, cron) |
| **Scope** | Narrow vertical (5 categories, 16 tools) | Broad (49 tool dirs, arbitrary code/shell/web) | Broad (multi-frontend, multi-platform, plugins) |
| **Agent count** | 2 LLM agents (Dispatch + Actor) + 1 classifier | 1 primitive (`QueryEngine`), 3 modes (sub/fork/coord) | 1 conversation loop, recursive via delegate |
| **Orchestrator** | Deterministic Ruby pipeline (10 steps, transactional) | `QueryEngine` ReAct loop (streaming, tool-use) | `agent/conversation_loop.py` ReAct loop |
| **LLM role** | Plan + narrate only; outer pipeline is pure Ruby | LLM drives the entire loop | LLM drives the entire loop |
| **Tools** | 16 (10 read + 6 write), `RubyLLM::Tool` subclasses | ~49 tool dirs, schema + executor + UI per tool | Python modules in `tools/registry.py` |
| **Tool sourcing** | Hardcoded, category-gated whitelist | Filesystem-discovered, feature-flagged | Registry + plugins + MCP bridge |
| **Safety** | Regex `ConfirmGate` + prior-turn rule + 7-layer defense in depth | `useCanUseTool` hook (plan/worktree/policy) | `tool_guardrails` + approval prompts |
| **Confirmation** | Math-guaranteed (regex ∧ structured `status:"confirmation"`) | Plan mode + per-tool permission checks | Per-tool approval (LLM-mediated) |
| **Memory** | Sliding-window 40 msgs + Mistral summary at 100 | `src/memdir/` long-lived + per-agent memory | Curator extracts memories + skills post-turn |
| **Self-improvement** | None (deterministic by design) | Skills (lazy-loaded prompt fragments) | Full curator loop: memories + skills + SOUL |
| **Providers** | DeepSeek (plan) + Mistral (classify/act) | Descriptor-first (Anthropic, OpenAI, Gemini, Bedrock, …) | Adapter-first (Anthropic, OpenAI, Gemini, Bedrock, Copilot, …) |
| **Persistence** | Postgres tenant schema (chats, messages, AR domain) | Filesystem + state in `AppState.ts` | SQLite + FTS5 (`hermes_state.py`) + kanban DB |
| **Frontends** | ActionCable WebSocket + React UI | CLI / SDK / Ink TUI | TUI, gateways (TG/Discord/Slack/WA/Signal), ACP, MCP, cron, web |
| **Subagents** | None (deliberate — split is planner/executor, not parent/child) | `AgentTool` spawns recursive `QueryEngine` | `delegate_tool` spawns recursive conversation loop |
| **Determinism** | High (Ruby pipeline + DB transaction wraps the turn) | Low (LLM-driven loop with hooks) | Low (LLM-driven loop with guardrails) |
| **Extensibility** | Closed (16 tools, 5 categories — change = code change) | Open (FS-discovered agents/skills/MCP/plugins) | Open (plugins, MCP bridge, skills hub, optional MCPs) |

---

## 2. Architectural philosophy

The three systems sit on different points of one spectrum: **how much of the turn is LLM-driven vs. deterministic code**.

```
Pure code  ←─────────────────────────────────────────→  Pure LLM
              Assistant v3                                OpenClaude
                                                         Hermes
```

### 2.1 Assistant v3 — "LLM in a cage"

The orchestrator's `#run_pipeline` is the canonical request flow. The LLM is invited into **three** discrete points:

1. `CategoryClassifier.classify` (Mistral, structured output, 1 of 5 enum values)
2. `chat_dispatch.ask(message)` (DeepSeek, JSON plan with `status` enum)
3. `actor_chat.ask(parsed.prompt)` (Mistral, tool-use loop over a pre-filtered whitelist)

Everything else — branching, state transitions, write authorization, transaction boundaries — is plain Ruby inside `ActiveRecord::Base.transaction`. The LLM **never decides** whether a write is allowed. That decision is the regex `ConfirmGate` ∧ the prior assistant turn's parsed `status`.

This is the inverse of the OpenClaude / Hermes default. Where they hand the model a tool catalog and let it freely chain calls, v3 hands the model a *plan*, then re-instantiates a fresh executor whose tool whitelist has already been narrowed by Ruby code that ran *before* the executor exists.

### 2.2 OpenClaude — "LLM as primary control flow"

`QueryEngine` is a classic ReAct loop. The model assembles the system prompt, streams a response, fires tool calls, and decides when it's done. Hooks (`useCanUseTool`) gate individual tool invocations, but the loop itself is the model's. Plan mode and worktree mode are *side states* that change the prompt and permissions — they don't replace the loop with a deterministic pipeline.

"Agents" in OpenClaude are recursive `QueryEngine` runs (subagent / fork / coordinator-worker). All three flavors share the same primitive; what differs is the prompt, the tool filter, and the isolation boundary.

### 2.3 Hermes — "LLM with a learning loop"

Same ReAct shape as OpenClaude, plus a **curator** that runs after each turn to extract memories, propose new skills, and update identity (`SOUL`) files. The agent literally writes its own future system prompt. Tool execution flows through guardrails + approval, but again, the loop is the model's.

Hermes also goes further on **delivery surface area** — it's not a terminal agent, it's a multi-platform service (Telegram, Discord, Slack, WhatsApp, Signal, ACP, MCP, cron). The agent core is identical across all of them.

---

## 3. Side-by-side: the agent loop

### 3.1 Assistant v3 (deterministic, single transaction)

```text
TRANSACTION:
  negative? && dispatch_open?    → close + reply, RETURN
  category = inherit_or_classify
  out_of_scope?                  → close + reply, RETURN
  gate          = ConfirmGate.evaluate(chat, message)
  chat_dispatch = resolve_chat_dispatch(chat, category)
  turns ≥ 10?                    → close + reply, RETURN
  prior_status  = previous_dispatch_status(chat_dispatch)
  parsed        = dispatch.ask(message)   # DeepSeek (planner, read-only)
  case parsed.status
    "done"         → actor.ask(parsed.prompt) with intersected whitelist
    "confirmation" → forward confirmation_message, dispatch stays OPEN
    "pending"      → forward confirmation_message, dispatch stays OPEN
    else           → PARSE_FAILURE_REPLY
COMMIT
```

The shape is **a switch statement, not a loop**. The only loop is *across staff turns* (multi-turn confirmation), not within a turn.

### 3.2 OpenClaude (ReAct loop)

```text
QueryEngine.run:
  assemble systemPrompt + tools + hooks
  loop:
    stream LLM
    parse tool_use blocks
    for each tool_call:
      useCanUseTool(tool, args)   # permission hook
      tool.execute(args)
      stream result back
    if no tool_use: break
```

Loop length is bounded only by model behavior and prompt-engineered stopping conditions.

### 3.3 Hermes (ReAct loop + curator)

```text
conversation_loop.run:
  load memories + soul + skills → build prompt
  loop until final answer:
    provider.send(messages, tool_schemas)
    if tool_calls:
      guardrails + approval
      tool.execute → tool_result_storage
    else:
      stream answer, persist turn
    if context near budget: compress
  curator.async_post_turn:        # extracts memories, proposes skills, updates SOUL
```

Same shape as OpenClaude, plus the async curator hook closing the learning loop.

---

## 4. Safety models

This is the area where the three diverge most.

### 4.1 Assistant v3 — Math-guaranteed write gate

The single enforcement point is `Orchestrator#compute_allowed_writes`:

```ruby
ActorAgent.tool_whitelist
  = parsed.tool_names                # what the planner named
    ∩ ToolRegistry[category, :open]  # category-allowed tools
    ∩ {write? ? gate == :open && prior_status == "confirmation" : true}
```

Writes execute **iff** both:

1. The last assistant message in the open dispatch child parsed to `status: "confirmation"` (prior-turn rule).
2. The user message matches `ConfirmGate::AFFIRMATIVE` anchored regex (regex floor).

Both signals are *non-LLM-controlled* — one is a regex match on user text, the other is a structured field from the planner's JSON, validated against a fixed enum. A jailbroken planner that returns `{status: "done", tool_names: [queue_customer]}` without a prior confirmation turn has its write tools **stripped before the actor is even instantiated**. The actor sees `tool_whitelist: []` and can only narrate.

Defense in depth: 7 layers (regex floor → prior-turn rule → category gating → parse failure → planner is read-only → iteration cap → DB transaction).

### 4.2 OpenClaude — Hook-based per-call permission

`useCanUseTool` is the chokepoint. It respects plan mode, worktree mode, and user policy. Permissions are evaluated *at tool-call time*, not pre-computed before the loop runs. Plan mode is a separate state that swaps the prompt and tool filter to disallow writes.

This is more flexible (the loop can adapt mid-turn) but provides weaker formal guarantees — a malicious or jailbroken model could potentially probe permissions or chain reads to leak info before a write is denied.

### 4.3 Hermes — Guardrails + interactive approval

`tool_guardrails` runs a pre-flight check on each tool call. For dangerous operations, it surfaces an approval prompt to the user (`approval.py`, `edit_approval.py`). Safety modules (`tirith_security`, `threat_patterns`, `url_safety`, `website_policy`, `path_security`, `redact`, `file_safety`) provide pattern-based checks.

This is closer to OpenClaude's per-call model, with a richer pattern-matching surface and an explicit human-in-the-loop escape hatch.

### 4.4 Why v3 is different

OpenClaude and Hermes are *general-purpose* — they cannot pre-compute a whitelist because they don't know what task the user wants. They must gate at execution time. v3 *can* pre-compute because the category classifier collapses every possible request into one of 5 buckets, each with a fixed tool set.

The tradeoff is rigidity: adding a new capability to v3 means updating `CATEGORY_TOOLS`, writing a new `Assistant::Tools::*` subclass, and re-recording VCR cassettes. Adding a capability to OpenClaude/Hermes is a filesystem drop.

---

## 5. Tool systems

| | **v3** | **OpenClaude** | **Hermes** |
|---|---|---|---|
| Count | 16 | ~49 directories | dozens, plugin-extensible |
| Base class | `RubyLLM::Tool` | `Tool` interface w/ `prompt.ts` + `<Name>Tool.tsx` + `constants.ts` | Python module w/ JSON schema + executor fn |
| Discovery | Hardcoded `ToolRegistry::TOOL_CLASSES` | `feature(...)` flags + `src/tools.ts` aggregator | `tools/registry.py` + plugins + MCP bridge |
| Schema delivery | Inline in prompt | Schemas can be deferred via `ToolSearchTool` to keep prompt slim | Inline; lazy deps loaded on first call |
| Read/write split | `read?` / `write?` class methods, mutually exclusive | None enforced at tool level | None enforced at tool level |
| Error contract | `{error: "duplicate"}` Hash with stable error names | Per-tool | Per-tool |
| Categories | `:customer_ops`, `:session_ops`, `:report`, `:multi`, `:out_of_scope` | Filesystem/Shell/Agents/Planning/External/Misc | Filesystem/Shell/Browser/Subagents/Skills/Memory/Messaging/Kanban/MCP/Web/Vision/Productivity/Auth/Safety |

The `read?`/`write?` split is unique to v3 and is what makes the safety invariant possible. Without it, `compute_allowed_writes` cannot decide what to strip.

---

## 6. Memory and learning

| | **v3** | **OpenClaude** | **Hermes** |
|---|---|---|---|
| Conversation memory | Sliding window 40 msgs in AR | In-process + persisted | SQLite + FTS5 |
| Compaction | Mistral summarises at 100 msgs into `role: :summary` | Hooks (`compaction`) in `QueryEngine` | `ContextCompressor` + in-turn `StreamingContextScrubber` |
| Cross-session memory | None | `src/memdir/` (MEMORY.md + per-memory files) | `memory_manager` + optional Honcho dialectic memory |
| Skill system | None | `SkillTool` + `src/skills/` (lazy-loaded MD prompt fragments) | `skills_hub` + curator can author new skills |
| Self-modification | None | Skills are written by user, not agent | Curator proposes skills + edits SOUL |
| Past-session recall | Limited (chat history only) | Via memory files | FTS5 `session_search_tool` over all past sessions |

v3 is deliberately *forgetful* outside the current chat — every staff turn starts from "what's in the dispatch child + last 40 messages". This is appropriate for a transactional ops domain where stale state is a liability (e.g. "yes" applied to yesterday's confirmation would be a bug).

---

## 7. Provider abstractions

### 7.1 v3 — Hardcoded, narrow

Two providers, three roles:

| Role | Provider | Model |
|---|---|---|
| Classify | Mistral | `mistral-small-latest` |
| Plan | DeepSeek | `deepseek-v4-pro` (`assume_model_exists: true`) |
| Execute / narrate | Mistral | `mistral-small-latest` |
| Compact | Mistral | `mistral-small-latest` |

No fallback, no credential rotation, no rate-limit tracking. If DeepSeek 5xxs, the turn surfaces as `PARSE_FAILURE_REPLY` and the dispatch stays open for retry.

### 7.2 OpenClaude — Descriptor-first

Documented in `docs/architecture/integrations.md`:

- **Descriptors** declare capabilities, catalogs, auth, transport
- **Registry** loads them
- **RouteMetadata** resolves active descriptor per env/profile
- **Transport** layer executes: Anthropic, Gemini, OpenAI-compatible shim, Bedrock, Vertex, Foundry, GitHub Copilot dual-mode

Provider behavior is **data, not code branches**. Adding a provider means adding a descriptor, not editing the agent loop.

### 7.3 Hermes — Adapter-first with rich cross-cutting

Each provider is an adapter (`anthropic_adapter.py`, `gemini_native_adapter.py`, `bedrock_adapter.py`, etc.) coordinated by `runtime_provider`. Cross-cutting concerns:

- `credential_pool.py` — rotation across keys
- `usage_pricing.py`, `account_usage.py`, `nous_rate_guard.py`, `rate_limit_tracker.py` — cost/rate accounting
- `model_metadata.py` — capability matrix (tools, vision, caching, context, pricing)
- `message_sanitization.py` — normalises message shape pre/post call
- `error_classifier.py` + `retry_utils.py` — failover with jittered backoff

Hermes treats the provider layer as a **first-class concern with operational telemetry**. OpenClaude is similar but leans more on descriptor cleanliness. v3 has no such layer because it doesn't need one — two providers, two API keys, no fallback story.

---

## 8. Transport and frontends

### v3 — One frontend, one transport

```
React UI → ActionCable WS → ChatChannel → GoodJob (ChatAskJob) → Orchestrator
```

Single-threaded per-account (one parent chat per account), async via GoodJob, broadcast back via ActionCable.

### OpenClaude — Three entrypoints, one engine

CLI, SDK, headless runners all construct a `QueryEngine`. The Ink (React-in-terminal) UI renders streamed events from the engine. Multi-process and remote-agent transports exist via `src/bridge/`, `src/grpc/`, `src/remote/`.

### Hermes — Many frontends, one core

Telegram, Discord, Slack, WhatsApp, Signal, TUI/CLI, ACP (for editors), MCP, cron, web — all feed into the same `agent/conversation_loop.py`. `gateway/platform_registry.py` registers per-platform handlers. The agent doesn't know or care which platform it's on.

This is the biggest *operational* difference: v3 is an internal staff tool with one UI; Hermes is a multi-platform service.

---

## 9. Persistence

| | **v3** | **OpenClaude** | **Hermes** |
|---|---|---|---|
| Primary store | Postgres tenant schema (`ros-apartment`) | Filesystem + `AppState.ts` | SQLite (WAL + FTS5) `hermes_state.py` |
| Conversation | `assistant_chats`, `assistant_messages`, `assistant_tool_calls` | Session files | SessionDB with FTS5 search |
| Domain data | `customers`, `calendar_events`, `orders`, etc. (real business state) | None (it's a coding agent) | Kanban DB (`tools/kanban_tools.py`), credentials, process registry |
| Transactional boundary | `ActiveRecord::Base.transaction` wraps the whole turn | Per-tool side effects | Per-tool side effects |
| Multi-tenancy | Yes (schema-per-org via apartment) | No | No |

The transactional boundary is the v3 superpower for safety. A tool raise rolls back the entire turn — there is no "half-applied" state. OpenClaude and Hermes have no equivalent because their tools touch the filesystem, shell, network — things you can't roll back.

---

## 10. State machines

### v3 — Explicit, encoded in AR `status` columns

Three state machines documented in §5 of `architecture_v3.md`:

1. **Dispatch child chat lifecycle** — `Open → Closed_done | Closed_cancelled | Closed_capped`. The open dispatch child *is* the pending state — no separate `pending_action` column.
2. **Session lifecycle** (`Calendar::Event.status`) — `none → upcoming → in_session → occured`. All session writes share this single state machine.
3. **Actor child chat lifecycle** — `Open → Closed`. One-shot, always closed after one ask.

### OpenClaude / Hermes — Implicit in the conversation

No equivalent. State exists in the message history and is interpreted by the model. "Pending" or "in progress" is whatever the LLM decides it means.

This is a domain difference: a session has a real-world physical state (the customer is/isn't sitting in the chair) that the LLM cannot be the source of truth for. A coding agent's "state" is just whatever's in the file system.

---

## 11. Determinism gradient

```
v3                              OpenClaude / Hermes
├─ Pipeline: pure Ruby          ├─ Pipeline: LLM-driven loop
├─ Routing: deterministic       ├─ Routing: LLM-decided
├─ Tool selection: intersection ├─ Tool selection: LLM-named
├─ Permission: pre-computed     ├─ Permission: per-call hook
├─ Tx boundary: yes             ├─ Tx boundary: none
└─ LLM calls: 3 (classify,     └─ LLM calls: 1..N per turn
   dispatch, actor)                (until model emits final)
```

v3 trades flexibility for **provable safety properties**. The other two trade safety for **generality**.

---

## 12. What v3 borrows from the OpenClaude/Hermes tradition

- **Tool-use loop** (the actor's `ask` is a normal RubyLLM tool-use loop, identical in shape to either)
- **Read/write separation as a property of tool classes** (Hermes hints at this with `tool_guardrails`; v3 makes it formal)
- **Structured output for planning** (OpenClaude uses `response_format` widely; v3 does the same with DeepSeek's JSON mode)
- **Prompt caching awareness** (mentioned in OpenClaude's "cache-aware prompt assembly"; v3's child chats and sliding window are designed with this in mind)
- **Defensive parsing** (`ParsedDispatchResponse` parallels OpenClaude's tolerance for malformed tool blocks)

## 13. What v3 deliberately rejects

- **LLM-driven control flow** — the pipeline is Ruby. The LLM decides *what* to do, not *whether* to do it.
- **Filesystem-discovered tools** — adding a tool is a code review event, not a config drop. This is appropriate for a domain that writes to a real business database.
- **Recursive subagents** — there is no `AgentTool` / `delegate_tool` equivalent. The two-agent split is **planner vs. executor**, not parent vs. child. Both are children of the same parent staff chat, both close after the turn.
- **Self-improving memory** — no curator, no skills, no SOUL. Determinism over learning.
- **Per-call permission hooks** — write authority is intersected once at the top of the actor stage. There is no `useCanUseTool` equivalent inside the actor loop.

## 14. When would v3's design break down?

The architecture works because:

1. The domain has < 10 categories that classify cleanly.
2. The tool surface is small enough to enumerate by hand.
3. Writes are discrete and idempotent enough to wrap in one DB transaction.
4. Confirmation is a real product requirement (staff want a "are you sure?" gate, not autonomous execution).

If any of those break — say, the domain grows to dozens of categories, or tools need to chain across long-running async processes — the deterministic pipeline becomes a liability. At that point the design would need to bend toward the OpenClaude/Hermes pattern: hand more control to the model, gate at execution time, and accept weaker formal guarantees in exchange for flexibility.

---

## 15. Initial system prompts

The three systems differ as much in *what they load into the model's initial context* as they do in their runtime architecture. This section compares the canonical text each model sees before its first user turn.

### 15.1 Structural differences

| Dimension | **Assistant v3** | **OpenClaude** | **Hermes** |
|---|---|---|---|
| **Prompts per session** | 3 distinct prompts (classifier, dispatch, actor) | 1 system prompt per `QueryEngine` | 1 system prompt per session |
| **Lifetime** | Rebuilt per LLM call via `instructions do...end` block | Built per engine via `fetchSystemPromptParts`; cache-aware | Built once via `build_system_prompt`; cached on `agent._cached_system_prompt`, rebuilt only after compression |
| **Source format** | Ruby heredocs inside agent classes | Composed from many `systemPrompt*` parts (TS) | Three ordered tiers (stable / context / volatile) joined with `\n\n` |
| **Identity preamble** | None — role/job description only ("You are the DispatchAgent for Care Connect") | Claude Code identity | Loaded from `SOUL.md` or hard-coded `DEFAULT_AGENT_IDENTITY` |
| **Tool catalog injection** | Static interpolation of `ToolRegistry.tool_catalogs` for the active category | Deferred via `ToolSearchTool` to keep tools-block cacheable; agent listing as separate `agent_listing_delta` attachment | Conditional behavioural guidance blocks per loaded tool family |
| **Cache strategy** | Per-turn rebuild — no prompt cache benefit | Tools-block + agent-listing engineered to stay cacheable across MCP/plugin churn | Day-precision (not minute-precision) timestamp; ephemeral text injected at call time only |
| **i18n / personalization** | `Translation.t(:attribute)` resolves locale keys at prompt-build time | Per-user settings | `USER.md` profile + memory snapshot in volatile tier |
| **Schema in prompt** | DispatchAgent embeds explicit JSON output schema + 9 worked examples | Schemas live in tool blocks, not prompt | Schemas are provider-native |
| **Self-modification** | None — prompts are code-reviewed Ruby | None at runtime (skills are user-authored MD) | Curator can rewrite `SOUL.md` / skills after a turn |

### 15.2 Assistant v3 — three specialized prompts

v3 doesn't have *a* system prompt — it has three, one per LLM call. None contains an identity preamble; each is a job description tailored to a single decision the model must make.

**1. `CategoryClassifier::SYSTEM_PROMPT` (~25 lines).** Minimal spec — six categories (`customer_ops`, `session_ops`, `report`, `multi`, `meta`, `out_of_scope`) with one example phrase each, plus "Return ONLY the category via structured output." Pinned at process load. The classifier sees no tools — its only output is one of six enum values.

**2. `DispatchAgent#instructions` (~460 lines).** The largest prompt by far. Built per-turn inside `instructions do...end` so it can interpolate the active category's tool catalog (`#{ToolRegistry.tool_catalogs}`). Sections:

- Role + scope ("DispatchAgent for Care Connect")
- Auto / confirmation / write tool tiering rules
- Markdown formatting conventions (bold codes, numbered lists for menus, GitHub `[!WARNING]` alert blocks)
- Strict JSON output schema (`status` / `prompt` / `confirmation_message` / `tool_names` / `options`)
- Choice-options contract (`{label, value}` pairs + value-matching rules)
- Tool catalog (interpolated per category)
- Code identification rules (`C…` → customer, `P…` → provider, `SVC-` → service, etc.)
- Customer disambiguation flow
- Session-start rules in 7 numbered steps (grammar → customer lookup → provider lookup → service lookup → queue check → busy-provider → two-step chain)
- Report formatting rules (markdown bullets + alert blocks + human-readable durations)
- **9 worked examples** covering missing info, queue-only, write-gate, confirmed-write execution, auto chain, read-only, customer-not-found, full report, scoped report, busy provider with options, ambiguous customer

This is the *playbook* — it tells DeepSeek how to think about every category of staff request and how to shape its JSON output. The model never needs to reason about whether to write — that decision is folded into the auto/write tiering rules baked into the prompt.

**3. `ActorAgent#instructions` (~100 lines).** Tight executor brief:

- Role: "executor stage" — no asking, no re-confirming, no inferring intent from history
- Hard constraints (no questions, no re-confirm, no narration between chained tool calls)
- Error handling: `error` key in tool return → stop + narrate
- Per-tool procedures: session start (chain), already-queued start, finish, customer create/update, add-item-to-order, read/report
- Narration format (≤3 sentences, codes in replies, no apologies on success)

Notable design choice: both DispatchAgent and ActorAgent build their prompts inside RubyLLM's `instructions do...end` blocks — re-evaluated on each call. The cost is no prompt-cache warmth between turns; the benefit is that per-turn dynamic context (e.g. resolved `category` for tool-catalog interpolation) ships as literal prompt text, not as a separate message.

A legacy `Assistant::PromptBuilder::BASE_PROMPT` (~130 lines) survives in `services/prompt_builder.rb` from the v2 era but is no longer wired into the orchestrator. The v3 flow uses dispatch + actor exclusively.

### 15.3 OpenClaude — cache-aware part assembly

OpenClaude's `fetchSystemPromptParts` (in `src/QueryEngine.ts`) assembles the system prompt from many `systemPrompt*` parts. Key properties:

- **One prompt per `QueryEngine`** — subagents get their own engine, hence their own prompt. Fork subagents inherit the parent prompt (sharing cache); fresh subagents get a slimmer prompt tuned to their tool filter.
- **Cache-aware composition.** Tool schemas can be deferred and surfaced through `ToolSearchTool`, keeping the tools-block cacheable across MCP/plugin churn. Agent listing is moved into a separate `agent_listing_delta` attachment (gate `tengu_agent_list_attach`) so adding/removing agents doesn't bust the tool-schema cache.
- **Side-state modifiers.** Plan mode and worktree mode swap parts of the prompt and the tool filter — they don't replace the loop, they *modify* the prompt and permission hook (`useCanUseTool`).
- **Coordinator mode** swaps in a slimmer dispatcher-focused prompt for the manager, while worker subagents get a fixed tool whitelist baked into their prompts.

The system prompt is effectively a **runtime concatenation of feature-flagged blocks**, where each block is cacheable until its inputs change. The design is optimized for the case where users add MCP servers, plugins, or agents mid-session without invalidating the upstream prompt cache.

### 15.4 Hermes — three-tier session-stable prompt

Hermes' `build_system_prompt` (in `agent/system_prompt.py`) assembles three tiers joined with `\n\n`:

| Tier | Contents |
|---|---|
| **Stable** | Identity (`SOUL.md` or `DEFAULT_AGENT_IDENTITY`), `HERMES_AGENT_HELP_GUIDANCE`, `MEMORY_GUIDANCE`, `SESSION_SEARCH_GUIDANCE`, `SKILLS_GUIDANCE`, `KANBAN_GUIDANCE`, `COMPUTER_USE_GUIDANCE`, Nous subscription block, `TOOL_USE_ENFORCEMENT_GUIDANCE`, model-family operational guidance (`GOOGLE_MODEL_OPERATIONAL_GUIDANCE` / `OPENAI_MODEL_EXECUTION_GUIDANCE`), skills prompt, environment hints, active-profile hint, platform hint |
| **Context** | Caller-supplied `system_message` + context files discovered under `TERMINAL_CWD` (`AGENTS.md`, `.cursorrules`, etc.) |
| **Volatile** | Memory snapshot, `USER.md` profile, external memory provider block, conversation-start date / session ID / model / provider |

Built once per session, cached on `agent._cached_system_prompt`, rebuilt only after a context-compression event. Identity is **persona-stable** — `SOUL.md` is *the* override surface (warm/playful, concise/technical, etc.), and the curator can rewrite it after a turn. Hermes literally lets the agent author its own future system prompt.

Cache discipline: timestamps are **day-precision, not minute-precision** — minute-level resolution would invalidate the prefix-cache KV on every rebuild boundary. Ephemeral additions go through `ephemeral_system_prompt` at API-call time and are deliberately excluded from `_cached_system_prompt` so they cannot poison the cache.

### 15.5 Side-by-side: prompt content shape

| Concern | **v3 (DispatchAgent)** | **OpenClaude** | **Hermes** |
|---|---|---|---|
| Identity | "You are the DispatchAgent for Care Connect" — role, not persona | Claude Code identity | `SOUL.md` persona (with default) |
| Tool guidance | Tool-by-tool procedures + interpolated catalog | Per-tool `prompt.ts` files referenced by name | Conditional guidance blocks per loaded tool family |
| Examples in prompt | 9 worked JSON I/O examples | None embedded | None embedded; relies on skills |
| Output format | Strict JSON schema (`response_format: json_object` + RubyLLM schema DSL) | Provider-native tool calls | Provider-native tool calls |
| Error contract | Spelled out in ActorAgent prompt: `error` key → stop + narrate | Per-tool | Guardrails surface errors; LLM handles |
| Memory / context | Sliding window 40 msgs in chat history (not in prompt) | `src/memdir/` references + memory tool | Memory snapshot in volatile tier |
| Self-modification | None — prompts are reviewed Ruby | None at runtime | Curator edits `SOUL.md` + skills |
| i18n surface | `Translation.t(:attribute)` per tenant locale | Per-user settings | `USER.md` profile |

### 15.6 Why the difference?

Each system's prompt shape is a direct consequence of its safety model and determinism gradient:

- **v3** needs DispatchAgent to emit a **strict, machine-parseable JSON envelope** because the orchestrator does the routing. The prompt is huge because every routing branch (auto / confirmation / pending / done) has to be specified, and 9 worked examples are cheaper than risking a malformed JSON in production. ActorAgent's prompt is small because all the *thinking* already happened in dispatch.
- **OpenClaude** needs a **slim, cacheable** prompt because the model drives the loop and the tool surface churns (MCP, plugins). The clever bit is the deferred-schema mechanism: the model can fetch a tool schema via `ToolSearchTool` instead of every schema living in every turn's prompt.
- **Hermes** needs a **persona-stable** prompt because identity is a product feature ("helpful, knowledgeable, direct"). The three-tier structure makes the stable/context/volatile boundaries explicit so the curator can rewrite SOUL without invalidating everything else, and day-precision timestamps protect cache warmth on a multi-hour session.

### 15.7 What v3's prompt design forecloses

By baking dispatch logic into a single ~460-line per-turn heredoc, v3 rules out several patterns the other two embrace:

- **No prompt-cache warmth across turns.** Per-turn rebuild defeats Anthropic-style prefix caching. The cost is hidden by the fact that DeepSeek + Mistral Small are cheap relative to frontier Anthropic models.
- **No filesystem-discovered skills.** Adding a routing rule means editing `dispatch_agent.rb` and re-recording VCR cassettes — a code review event, not a config drop.
- **No identity drift.** There is no SOUL — the agent's persona is hard-coded into the heredoc and reviewed in PRs.
- **No mid-session reconfiguration.** Plan mode, worktree mode, profile switching — none of these exist in v3 because prompt and pipeline are tightly coupled.

These are deliberate tradeoffs. v3 treats the prompt as **code** — reviewable, testable, deterministic. OpenClaude and Hermes treat the prompt as part of the **runtime configuration surface** — discoverable, extensible, partially self-authored. The choice mirrors the determinism gradient in §11: prompt-as-code on the deterministic end, prompt-as-runtime-data on the LLM-driven end.

---

## 16. Summary

| Question | Answer |
|---|---|
| "Is v3 like Claude Code?" | No. Claude Code (OpenClaude) is LLM-driven; v3 is Ruby-driven with LLM steps. |
| "Could v3 swap in Claude as its model?" | Yes — provider is pluggable via `RubyLLM`. DeepSeek/Mistral are choices, not constraints. |
| "Could OpenClaude/Hermes be used as the staff ops assistant?" | Technically yes, but the safety invariant (regex ∧ structured prior-turn) cannot be expressed in their permission model. You'd be trusting the LLM not to fire a write. v3 trusts math. |
| "What's the biggest single design choice?" | The two-agent split + intersection whitelist. Everything else follows from it. |
| "What's the closest analogue in the other two?" | OpenClaude's plan mode + tool filter is the closest analogue, but plan mode is a global state, not a per-turn intersection. |
| "How do the system prompts differ?" | v3 has 3 small per-LLM-call prompts (classifier + dispatch + actor) rebuilt per turn. OpenClaude has 1 cache-aware composed prompt per `QueryEngine`. Hermes has 1 three-tier (stable/context/volatile) prompt cached for the whole session. v3 has no identity; Hermes has a SOUL the agent can rewrite. |

---

## 17. References

- [`architecture_v3.md`](./architecture_v3.md) — full v3 spec
- [`../OPEN_CLAUDE_ARCHITECTURE.md`](../OPEN_CLAUDE_ARCHITECTURE.md) — OpenClaude reference
- [`../HERMES_AGENT_ARCHITECTURE.md`](../HERMES_AGENT_ARCHITECTURE.md) — Hermes reference
- ADR 0014 — LLM Orchestrator architecture
- ADR 0013 — Task-scoped agent architecture (superseded)
