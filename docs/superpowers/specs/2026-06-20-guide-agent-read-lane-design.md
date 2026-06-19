# Read/write agent split via a tool-enabled GuideAgent

**Date:** 2026-06-20
**Status:** Design approved — pending implementation plan
**Area:** `app/domains/assistant`

## Problem

Read-only requests take an over-engineered path. Today `:report` ("how's
today going?", "summary", scoped stats) is classified and then routed through
the **write pipeline**:

```
:report -> DispatchAgent (DeepSeek v4 Pro, ~43KB prompt)
            -> route_dispatch -> ActorAgent (mistral-small) -> narration
```

That is **two LLM calls** plus the full write scaffolding — a child dispatch
chat, the confirm-gate / write-gate machinery, and a `MAX_DISPATCH_TURNS`
budget — for a request that never writes anything and never needs
confirmation.

Meanwhile `GuideAgent` already exists as the lightweight read lane: a single
mistral-small call that answers `:meta` platform-knowledge questions from
`PlatformKnowledge::CONTENT`. It has no tools, so it can only narrate static
knowledge — it cannot answer questions that need live data ("is Alice free?",
"who's waiting?", "what's today's revenue?").

The report-format logic is also split across two prompts: `dispatch_agent.rb`
(`## Reports` — which tools to call, concern thresholds, output format) and
`actor_agent.rb` (narration rules). The concern thresholds are additionally
duplicated (intentionally) into `PlatformKnowledge`.

## Scope

Consolidate all read-only intents onto a single tool-enabled `GuideAgent`,
leaving `DispatchAgent` → `ActorAgent` as a focused write lane.

GuideAgent will answer four kinds of read request:

- **Platform knowledge** (`:meta`) — how the platform works (unchanged).
- **Live lookups** (`:lookup`, new) — the current state of a specific entity:
  "find Bob", "is Alice free?", "what's Bob's phone?", "who's in the queue?".
- **Reports** (`:report`) — aggregate operational status and scoped stats,
  moved off the write pipeline.

### Non-goals

- Performing any action — this lane is strictly read-only.
- Changing tool *ownership*. Read tools remain available to DispatchAgent too
  (see "Intent-routing, not tool-ownership" below).
- Upgrading the model. GuideAgent stays on `mistral-small-latest`; regressions
  are caught by VCR-backed specs, and a model bump is deferred until/unless
  quality demands it.
- Supporting a report half inside a `:multi` turn on the *read* lane — `:multi`
  stays whole on the write lane (see Components §5).

## Key principle: intent-routing, not tool-ownership

This split routes by **intent**, not by tool. DispatchAgent keeps its read
tools (`find_customer`, `find_provider`, …) because write flows need them to
resolve entities first — "update Bob's phone" must `find_customer` before
`update_customer`. Read tools are simply *shared*: declared on both agents.

A `:lookup` classification means only "the user's intent is purely to read",
so we route to the cheap single-call GuideAgent instead of the heavy
confirm-gated DispatchAgent → ActorAgent pipeline.

## Approach

Chosen: **extend `GuideAgent` into the single read lane** and add a `:lookup`
category, giving GuideAgent all read tools. Rejected alternatives:

- **Two read agents** (mistral GuideAgent for `:meta`, a separate DeepSeek read
  agent for `:lookup`/`:report`). Better quality-per-cost knob, but
  reintroduces two read agents — the opposite of the consolidation goal.
- **Leave `:report` on the write pipeline, only enrich GuideAgent within
  `:meta`/`:report`.** Smaller change, but keeps reports paying for two LLM
  calls and leaves read logic split across two agents.

## Components

### 1. `ToolRegistry` (`tool_registry.rb`)

- Add a read-tool accessor for GuideAgent:

  ```ruby
  def read_tools
    TOOL_CLASSES.values.select(&:read?)
  end
  ```

- Remove the now-unused `CATEGORY_TOOLS[:report]` entry — `:report` no longer
  routes through `ToolRegistry.for` / the actor. `CATEGORY_TOOLS[:multi]`
  **keeps** its report tools (`count_walk_ins_today`,
  `count_new_customers_today`, `orders_summary_today`).

### 2. `GuideAgent` (`guide_agent.rb`)

- Declare read tools:

  ```ruby
  tools do
    Assistant::ToolRegistry.read_tools
  end
  ```

- Expand `instructions` to cover three modes from one prompt:
  - **Knowledge** — existing rules + `PlatformKnowledge::CONTENT` (unchanged).
  - **Lookup** — when the question is about a specific entity's current state,
    call the relevant `find_*` / `list_*` tool and narrate concisely; never
    write, never confirm.
  - **Report** — fold in the report-format and concern rules currently in
    `dispatch_agent.rb` `## Reports` and the narration rules in
    `actor_agent.rb`: full report calls all four read tools and formats one
    bullet per metric (Queue / Walk-ins / New customers / Revenue), markdown
    tables for multi-column data, human-readable durations, and a concerns
    block using `> [!WARNING]` alert notation. Concern thresholds are taken
    from `PlatformKnowledge` (waiting > 20 min; queue ≥ 5; $0 revenue past
    10:00; no walk-ins past noon).
- Stays `mistral-small-latest`, `temperature 0.3`, no write gate.

### 3. Classifier (`category_classifier.rb` + `category_centroids.rb`)

- Add `:lookup` to `CATEGORIES`.
- `SYSTEM_PROMPT`: add a `:lookup` section and sharpen boundaries —
  - `:lookup` — read the current state of a *specific* entity (no aggregation,
    no write). Examples: "find Bob", "is Alice free?", "what's Bob's phone?",
    "who's in the queue?".
  - `:report` — aggregate operational status / scoped stats.
  - `:meta` — how the platform works.
  - Move the `find` examples out of `customer_ops` into `:lookup`; resolve
    "who's waiting?" to `:lookup`.
  - Disambiguation: a `find`/state question → `:lookup`; a create/update/queue
    request → its ops category.
- `CategoryCentroids::EXAMPLES`: add `:lookup` phrasings; move the `find`
  phrasings out of the ops centroids.

### 4. Orchestrator (`orchestrator.rb`)

- Route all read categories through the existing guide path:

  ```ruby
  return run_guide(message:) if %i[meta report lookup].include?(category)
  ```

- `:report` therefore no longer calls `resolve_chat_dispatch`,
  `route_dispatch`, or `run_actor` — one fewer LLM call and no confirm/write
  gate for reads.
- Like `:meta` today, the read categories are **conversational asides**: they
  do NOT close an open write `DispatchAgent` child chat, so staff can ask
  "how's today going?" mid-write-flow and then resume. (`dispatch_open?`,
  `close_dispatch!`, and the confirm-gate short-circuits already filter on
  `DispatchAgent.name`, so a `GuideAgent` child chat never interferes.)
- `run_guide` and `resolve_guide_chat` are reused as-is (single GuideAgent
  child chat per conversation gives multi-turn read follow-ups memory for
  free). Error fallback to `PromptBuilder::META_REPLY` unchanged.

### 5. Write lane (`dispatch_agent.rb`, `actor_agent.rb`)

- `dispatch_agent.rb`: trim the standalone `## Reports / status` routing (pure
  reports no longer reach DispatchAgent). **Keep a slimmed report-format note
  scoped to the `:multi` case** so "create Bob and give me today's stats" still
  works in one turn. This is curated duplication — carry a SYNC comment
  pointing at GuideAgent's report instructions and `PlatformKnowledge`.
- `actor_agent.rb`: keep the `### Read / report requests` procedure and report
  narration — still exercised by the report half of a `:multi` dispatch.

### 6. Knowledge sync (`platform_knowledge.rb`)

Concern thresholds stay canonical in `PlatformKnowledge` (GuideAgent reads from
it). They are mirrored in the DispatchAgent `:multi` note. Update the existing
SYNC comment to name all mirrors (PlatformKnowledge ↔ DispatchAgent multi note
↔ GuideAgent report instructions, which derive from PlatformKnowledge).

### 7. Data flow

```
User message
  │
  ▼
Orchestrator#call ──► classify
  ├─ :meta   ─┐
  ├─ :lookup ─┼─► GuideAgent child chat.ask(message)  (1 mistral call,
  ├─ :report ─┘      with read tools)  ──► answer (status :done)
  │                     └─ on error ──► static META_REPLY fallback
  │   (read asides do NOT close an open write dispatch)
  │
  ├─ customer_ops / session_ops / attendance_ops / multi
  │          ─► DispatchAgent ─► route_dispatch ─► ActorAgent (writes;
  │                multi still composes its report half here)
  │
  └─ out_of_scope ─► fixed refusal
```

## Testing (RSpec, VCR-tagged for LLM calls)

- **GuideAgent**
  - Full report: composes the four read tools and renders the bullet format +
    a `> [!WARNING]` concern when a threshold trips.
  - Scoped stat: single-tool answer (e.g. "how many walk-ins today?").
  - Lookup: `find_*` question ("is Alice free?", "what's Bob's phone?")
    returns live data, never writes.
  - Knowledge (`:meta`) regression: still answers from `PlatformKnowledge`.
- **Classifier**
  - `:lookup` / `:report` / `:meta` separate correctly (centroid fast-path and
    LLM fallback).
  - No regression: create/update/queue/finish still classify to their ops
    category despite the `find` → `:lookup` move.
- **Orchestrator**
  - `:report` and `:lookup` route to GuideAgent with a single call and no
    dispatch child chat / actor run.
  - A read aside does not close an open write `DispatchAgent` child chat.
  - `:multi` ("create Bob and give me stats") still runs end-to-end on the
    write lane.

## Files touched

- `app/domains/assistant/services/tool_registry.rb` *(edit: `read_tools`; drop `:report` entry)*
- `app/domains/assistant/services/guide_agent.rb` *(edit: tools + report/lookup instructions)*
- `app/domains/assistant/services/category_classifier.rb` *(edit: `:lookup` category + prompt)*
- `app/domains/assistant/services/category_centroids.rb` *(edit: `:lookup` examples; move `find`)*
- `app/domains/assistant/services/orchestrator.rb` *(edit: route `:report`/`:lookup` to guide)*
- `app/domains/assistant/services/dispatch_agent.rb` *(edit: trim `## Reports` to a multi-only note + sync comment)*
- `app/domains/assistant/services/actor_agent.rb` *(verify: report narration retained for multi)*
- `app/domains/assistant/services/platform_knowledge.rb` *(edit: update SYNC comment)*
- `app/domains/assistant/ARCHITECTURE.md` *(edit: document the read/write split)*
- Specs + VCR cassettes for the above.
