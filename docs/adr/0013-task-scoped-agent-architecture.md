# ADR 0013: Task-Scoped Agent Architecture (v2)

> **Status: SUPERSEDED by [ADR 0014](./0014-llm-orchestrator-architecture.md) on 2026-05-20.**
> The task-scoped agent architecture has been replaced by an LLM-orchestrator + atomic tools model.

**Status:** Accepted
**Date:** 2026-05-16
**Supersedes:** ADR 0011

## Context

v1 used a supervisor pattern: `Assistant::ChatAI` (a `RubyLLM::Agent`)
routed every message through domain-scoped sub-agents (Customer/
Calendar/Commerce/Provider) via `SubAgentTool`s. The supervisor
relied on the LLM to decide confirmation state, multi-step
coordination, and tool dispatch — which produced inconsistent
output, confirmation bypass risk, and untestable state transitions.

## Decision

Adopt task-scoped agents:

- `Assistant::AI::Router` — thin LLM intent classifier + dispatch
- `Assistant::AI::Agents::*` — one Ruby state-machine class per
  intent (`:resolving → :confirming → :done`)
- `Assistant::AI::ToolExecutor` — pure ActiveRecord, no LLM
- `Assistant::AI::Planner` — multi-intent decomposition with a
  single plan-level confirmation
- `Assistant::AI::SessionStore` — persists plan state on
  `Assistant::Chat`

Confirmation is regex-matched in Ruby, not LLM-decided. The LLM is
used only for intent classification and structured field extraction;
every state transition is deterministic.

## Consequences

- **Predictable output** — return values are structured Hashes with
  three fixed shapes.
- **Independently testable** — each layer has its own unit/
  integration spec. Full v2 suite covers 128 examples without LLM
  calls (cassettes pinned).
- **New intent cost** — one new agent class + one TASK_MAP entry.
  No routing changes.
- **Lost capability** — v1's `ConversationalAgent` ("chat with me
  about anything") is gone. v2 refuses out-of-scope messages with a
  fixed reply. This is intentional per the staff-facing scope.
- **Embedding fast-path retired** — v1's `IntentRouter` /
  `DomainCentroids` are gone. v2 always sends fresh classifications
  to `mistral-small-latest`. Adds ~800ms per turn. Retraining
  centroids for v2 intents is possible as a future optimization.

## References

- Spec: `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`
- Plans 1-4: `docs/superpowers/plans/2026-05-{08,11,12}-care-connect-v2-*.md`
- Phase 9 sunset: `docs/superpowers/plans/2026-05-16-care-connect-v2-phase-9-sunset.md`
- Superseded ADR: `docs/adr/0011-sub-agent-inject-halt-pattern.md`
