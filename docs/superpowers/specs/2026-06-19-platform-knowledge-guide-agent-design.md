# Platform-knowledge help via a dedicated GuideAgent

**Date:** 2026-06-19
**Status:** Design approved — pending implementation plan
**Area:** `app/domains/assistant`

## Problem

Staff cannot ask the assistant to explain how the platform works. When a user
asks a conceptual question such as *"what are the types of customer?"* the
assistant fails in two compounding ways:

1. **Misclassification.** A `:meta` category already exists
   (`category_classifier.rb`) for "questions about the assistant itself —
   capabilities, help, how it works." But its training signal is thin:
   `CategoryCentroids::EXAMPLES[:meta]` contains only capability-discovery
   phrases ("what can you do", "help"), and the LLM classifier's `:meta`
   description is equally sparse. A concept question like "what are the *types*
   of customer?" misses the centroid and loses to the literal word "customer"
   in the LLM fallback, so it routes to an ops category.

2. **`DispatchAgent` returns `unfulfilled`, and the orchestrator drops it.**
   The ops-routed question reaches `DispatchAgent`, which correctly recognizes
   it has no tool and returns `status: "unfulfilled"` with a genuinely helpful
   explanation. But `Orchestrator#route_dispatch` only handles `done`, `auto`,
   `confirmation`, and `pending`; everything else falls into the `else` branch
   and is replaced with `PARSE_FAILURE_REPLY` ("I didn't catch that — could you
   restate the request?"). The helpful answer is thrown away.

3. **Even when routing works, `:meta` cannot teach.** The `:meta` path returns
   a *static* `PromptBuilder::META_REPLY` — a fixed capability bullet list. It
   answers "what can you do?" but cannot answer "what does patronage mean?" or
   "how does the queue work?"; it returns the same canned list regardless of
   the question.

Observed trace (lines abbreviated):

```
[user]      what are the types of customer?
[DispatchAgent → unfulfilled]  "I don't have a tool that lists customer types…
                                the patronage field shows :regular vs :walkin…"
[assistant] {"status":"failure","message":"I didn't catch that — could you
             restate the request?"}
```

## Scope

The assistant should answer four kinds of platform questions:

- **Domain concepts** — vocabulary and data model (patronage `:regular` vs
  `:walkin`, providers, services/products, sessions, queue, orders, code
  prefixes).
- **How-to guidance** — workflow steps for using the assistant (start a
  session, queue/cancel/transfer, finish/checkout, add items, mark a provider
  late/unavailable).
- **Capability discovery** — the high-level "what can you do?" menu (today's
  static `META_REPLY`).
- **Business rules / policy** — operational rules (report concern thresholds,
  cashier-session requirement, attendance → daily-guarantee effects).

### Non-goals

- Performing any action (this path is strictly read-only / informational).
- Loading knowledge from external files at runtime (no such pattern exists yet).
- Re-routing an `unfulfilled` DispatchAgent response into the GuideAgent
  (speculative; the classifier change is the primary fix, and surfacing the
  existing `unfulfilled` message is a sufficient backstop).

## Approach

Chosen: **A — a dedicated `GuideAgent`** grounded in a curated knowledge
module, with `:meta` routing to it. Rejected alternatives:

- **B — LLM-ify the `:meta` path inline in the orchestrator.** Smaller diff but
  the orchestrator currently delegates all LLM work to agents; inlining an LLM
  call muddies its role and leaves no testable agent boundary.
- **C — teach the `DispatchAgent` + add an `info` status.** Worst SRP fit. The
  `DispatchAgent` prompt is already `rubocop:disable Metrics/ClassLength`;
  mixing "drive write actions" with "teach the platform" makes it harder to
  reason about.

## Components

### 1. `Assistant::PlatformKnowledge` (new module)

A frozen heredoc constant — the single source of truth for staff-facing
platform knowledge, organized into the four scoped areas:

- **Concepts** — customer patronage (`:regular` vs `:walkin`), providers,
  services/products, sessions, queue, orders, code prefixes
  (`C… / P… / O… / Q… / SVC- / PRD-`).
- **How-to** — start a session, queue/cancel/transfer, finish/checkout, add
  items, mark a provider late/unavailable.
- **Capabilities** — supersedes the content of the current `META_REPLY`.
- **Business rules** — report concern thresholds (a customer waiting > 20 min,
  queue ≥ 5, $0 revenue past 10:00, no walk-ins past noon), cashier-session
  requirement for gated tools, attendance → daily-guarantee effects.

**Maintenance note:** several business-rule numbers also live in the
`DispatchAgent` prompt (`dispatch_agent.rb`, "## Reports" concern thresholds and
"## Cashier requirement"). This is intentional curated duplication. Both the
`PlatformKnowledge` module and the relevant `DispatchAgent` sections must carry
a cross-reference comment pointing at each other so they stay in sync.

### 2. `Assistant::GuideAgent` (new agent)

```
class Assistant::GuideAgent < RubyLLM::Agent
  include BaseAgent
  chat_model Chat
  temperature 0.3
  model "mistral-small-latest", provider: :mistral, assume_model_exists: true
  # no tools, no write gate
  instructions { <answer-style rules> + PlatformKnowledge::CONTENT }
end
```

- **Model:** `mistral-small-latest` — same tier as `ActorAgent` and the
  classifier. The job is knowledge-grounded narration, which is shaped like
  `ActorAgent`'s narration work, so the cheap tier is sufficient and keeps
  latency/cost low.
- **No tools, no inputs requiring a category, no write gate.** It answers
  directly from its instructions.
- **Answer-style rules (guardrails):** answer *only* from the knowledge doc;
  be concise; use GitHub-flavored markdown and entity codes where relevant;
  never invent facts or tools; never attempt or promise an action; for
  genuinely out-of-scope asks (refunds, exports, deletes, payments) point to
  the admin panel.

### 3. Classifier routing

So that concept / how-to / rule questions reliably reach `:meta`:

- **`CategoryCentroids::EXAMPLES[:meta]`** — add concept/how-to/rule phrasings,
  e.g. "what are the types of customer", "what does patronage mean", "walk-in
  vs regular", "how do I start a session", "how do I mark a provider late",
  "when is a concern raised", "how does the queue work".
- **`CategoryClassifier::SYSTEM_PROMPT`** — broaden the `:meta` description and
  examples, and add one disambiguation rule: a request that *seeks an
  explanation* (no specific action intent, no named entity to act on) → `:meta`;
  a request to *do* something → an ops category. Worked examples:
  - "how do I start a session?" → `:meta`
  - "start a session for John with Alice" → `session_ops`
  - "what are the types of customer?" → `:meta`
  - "find customer Bob" → `customer_ops`

### 4. Orchestrator changes (`orchestrator.rb`)

**a. `:meta` branch (currently `orchestrator.rb:78-80`).** Replace the static
`META_REPLY` return with a guide path:

- Resolve-or-create a single `GuideAgent` child chat for this conversation
  (mirrors `resolve_chat_dispatch`, but no category and no per-turn cap).
  Reusing one child chat gives multi-turn follow-ups ("what about walk-ins?")
  conversation memory for free.
- `guide_chat.ask(message)`, then add the answer as a normal assistant message
  with `status: :done` (the same envelope the `route_dispatch` `done`/actor
  branch uses).
- **Error fallback:** if the `GuideAgent` call raises, rescue and emit the
  static `PromptBuilder::META_REPLY` so help never hard-fails.
- `dispatch_open?`, `close_dispatch!`, and the confirm-gate short-circuits all
  filter by `DispatchAgent.name`, so a `GuideAgent` child chat does not
  interfere with the write-confirmation flow.

**b. `unfulfilled` backstop in `route_dispatch` (`orchestrator.rb:118`).** Add
the missing `when "unfulfilled"` case that surfaces
`parsed.confirmation_message` (the helpful text the DispatchAgent already
writes) as an assistant message, instead of letting it fall through to
`PARSE_FAILURE_REPLY`. This is the safety net for any concept question that
still slips into an ops category despite the classifier change.

### 5. Data flow

```
User message
  │
  ▼
Orchestrator#call ──► classify
  ├─ :meta  ──► GuideAgent child chat.ask(message) ──► answer  (status :done)
  │                         └─ on error ──► static META_REPLY fallback
  │
  └─ ops…   ──► DispatchAgent
                   ├─ done / auto / confirmation / pending  (unchanged)
                   └─ unfulfilled ──► surface confirmation_message  (new backstop)
```

## Message envelope (verify during implementation)

The current `:meta` branch adds `PromptBuilder::META_REPLY` as *raw string*
content, whereas every other branch wraps payloads as
`{ status:, message:, … }.to_json`. The GuideAgent answer will use the JSON
envelope (`{ status: :done, message: answer }.to_json`) to match the rest of the
pipeline. Confirm the frontend renders this envelope identically to how it
renders the existing `:done` actor replies before finalizing.

## Testing (RSpec, VCR-tagged for LLM calls)

- **`GuideAgent`** — answers a representative question from each of the four
  scopes (concept, how-to, capability, rule) using VCR cassettes; asserts the
  answer mentions the expected concept (e.g. `patronage`, `:regular`,
  `:walkin`).
- **Classifier** — the four sample concept/how-to questions classify as
  `:meta` (cover both the centroid fast-path and the LLM fallback); the paired
  ops examples still classify as their ops category (no regression).
- **Orchestrator**
  - `:meta` message produces a GuideAgent-composed answer.
  - GuideAgent error path falls back to `META_REPLY`.
  - An `unfulfilled` DispatchAgent response surfaces its
    `confirmation_message`, not `PARSE_FAILURE_REPLY`.

## Files touched

- `app/domains/assistant/services/platform_knowledge.rb` *(new)*
- `app/domains/assistant/services/guide_agent.rb` *(new)*
- `app/domains/assistant/services/category_centroids.rb` *(edit: `:meta` examples)*
- `app/domains/assistant/services/category_classifier.rb` *(edit: `:meta` prompt + disambiguation)*
- `app/domains/assistant/services/orchestrator.rb` *(edit: `:meta` branch + `unfulfilled` case)*
- `app/domains/assistant/services/dispatch_agent.rb` *(edit: cross-reference comment only)*
- `app/domains/assistant/ARCHITECTURE.md` *(edit: document the GuideAgent path)*
- Specs for the above.
