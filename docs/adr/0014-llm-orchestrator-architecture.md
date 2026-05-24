# ADR 0014: LLM-Orchestrator + Atomic Tools Architecture (v3)

**Date:** 2026-05-20
**Status:** Accepted
**Supersedes:** [ADR 0013](./0013-task-scoped-agent-architecture.md)

## Context

v2's task-scoped state-machine architecture was built when LLM tool-use was unreliable. With DeepSeek's native function-calling, the LLM can drive the conversation directly — composing tool calls, asking for missing fields, summarizing actions for confirmation — without bespoke agent state machines.

The "real assistant" feel staff want comes from letting the LLM compose. v2 had 9 hand-written agent classes and a TASK_MAP; v3 has 9 stateless tool classes and a turn-driver service.

## Decision

v3 architecture:

- `Assistant::Orchestrator` (turn driver) — classify → gate → resolve agent → ask → post-process.
- `Assistant::OrchestratorAgent` (`RubyLLM::Agent`) — per-turn dynamic `instructions` + `tools` blocks driving DeepSeek v4 Pro.
- 9 atomic `RubyLLM::Tool` subclasses backed by existing AR models. Read tools use `VectorEmbedding#hybrid_search`.
- Regex-anchored `ConfirmGate` enforces "no write tool without bare-affirmative confirmation."
- Pre-classifier (Mistral Small) selects category to slice the tool schema per turn. Bypassed on bare-affirmative when a pending action exists (inherits pending category).

Scope of the v3 POC: customer ops (find/create/update) + walk-in flows (find provider/service, queue, start/finish session). Orders, invoices, multi-intent planner, and Overview dashboard return in later phases.

## Notable findings during implementation

- **ruby_llm 1.14.1 tool-cache leak:** `Assistant::Chat#to_llm` caches the `RubyLLM::Chat`, and `apply_tools` early-returns on empty tool lists. Re-instantiating an Agent on the same chat with a different gate would leak prior tools. Worked around by using `OrchestratorAgent.find(chat.id, ...)` (forces fresh AR reload + reconfigure) instead of `OrchestratorAgent.new(chat: record, ...)`.
- **DeepSeek model name `deepseek-v4-pro`** isn't in ruby_llm's model registry; use `assume_model_exists: true` in the `model` macro.
- **Customer/Provider models use derived `full_name` from `PersonalDetails`** — the DB column is `name`, parsed via `Nameable.parse`. Tools set `customer.name = "John Smith"`, not `customer.full_name = ...`.
- **Catalog::Service has no duration column** — duration omitted from `find_service` payload.
- **`Calendar::Event` queue semantics:** `:upcoming` status means queued/waiting; `:in_session` means active. Verified via existing model comments and `enqueue!` helper.
- **Lifecycle completion (2026-05-21):** Two lifecycle gaps surfaced after
  the initial v3 ship — queued customers couldn't be promoted to in_session
  (verify_customer_uniqueness rejected start_walk_in_session's fresh-event
  approach), and finish_session was unreachable because no read tool
  exposed the in-session event_id. Resolved by removing start_walk_in_session
  + SessionOrchestrator.start! entirely; sessions now always flow through
  :upcoming → :in_session → :occured via composition of queue_customer →
  start_queued_session → finish_session. Added find_active_session(customer_id)
  for the finish lookup. Net tool count 10 → 11. See
  docs/superpowers/specs/2026-05-21-v3-lifecycle-completion-design.md.
- **Report intent (2026-05-21):** Re-added the v2 Overview capability
  decomposed into atomic read tools rather than a single aggregator. New
  :report category in CategoryClassifier loads list_queue +
  count_walk_ins_today + count_new_customers_today + orders_summary_today.
  LLM composes them — full report or scoped query. Tool count 11 → 14;
  category count 4 → 5 (active). Spec:
  docs/superpowers/specs/2026-05-21-v3-report-intent-design.md.

## Consequences

**Positive:**
- 9 tool classes (~50 LoC avg) replace 9 agent classes + state-machine base + planner.
- The LLM drives conversation flow naturally — no `:resolving → :confirming → :done` state transitions in code.
- Audit comes for free via `acts_as_chat`'s `assistant_messages` + `Assistant::ToolCall` records + existing `audited` / `public_activity` on AR models.

**Negative:**
- Two LLM providers in active use (Mistral + DeepSeek).
- More LLM dependency in the hot path.
- v2 features not yet ported (orders, invoices, planner, overview).

## Implementation

See `docs/superpowers/plans/2026-05-20-care-connect-v3.md`.
