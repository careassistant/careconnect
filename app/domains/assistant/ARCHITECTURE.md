# Assistant Domain Architecture

The Assistant domain owns the AI chat layer of Care Connect: it
classifies staff messages, dispatches them to task-scoped agents,
and emits replies through `ChatChannel`.

This document describes the v2 architecture. v1 (the `ChatAI`
supervisor + `*::SubAgentTool` pattern) was removed in the Phase 9
sunset — see ADR 0013.

## Layers

```
ChatAskJob (GoodJob)
     │
     ▼
Assistant::AI::Router
     │
     ├── resume mid-plan  → Assistant::AI::Planner.resume
     ├── resume mid-agent → TASK_MAP[active_agent].new(state).advance(msg)
     └── fresh turn       → IntentClassifier (LLM) → dispatch
                                  │
                                  ├── :multi          → Planner.plan
                                  ├── :out_of_scope   → OutOfScope.respond
                                  └── single intent   → Agents::*.new.advance(msg)
                                                               │
                                                               ▼
                                                       ToolExecutor.run(action, params)
                                                               │
                                                               ▼
                                                       ActiveRecord (existing v1 models)
```

## Modules

| Module | Responsibility |
|---|---|
| `Assistant::AI::Router` | Dispatch by intent symbol, resume mid-flow |
| `Assistant::AI::IntentClassifier` | LLM (Mistral Small) intent classification |
| `Assistant::AI::FieldExtractor` | LLM structured-output field extraction per agent |
| `Assistant::AI::Agents::*` | One Ruby state-machine class per intent |
| `Assistant::AI::ToolExecutor` | Action dispatch table → ActiveRecord, no LLM |
| `Assistant::AI::Planner` | Multi-intent decomposition + single confirmation |
| `Assistant::AI::PlannerDecomposer` | LLM service: split multi-intent message into tasks |
| `Assistant::AI::SessionStore` | Read/write `ai_session` JSONB on `Assistant::Chat` |
| `Assistant::AI::Broadcaster` | Append assistant `Message` → ChatChannel push |
| `Assistant::AI::OutOfScope` | Fixed-reply for refused intents |
| `Assistant::AI::SessionOrchestrator` | Transactional walk-in start/finish |
| `Assistant::AI::OrderEditor` | Add/remove line items on `Commerce::Order` |
| `Assistant::BaseAgent` | Plain-Ruby state-machine base for all task agents |
| `Assistant::NeedsClarification` | Structured exception for mid-resolution ambiguity |

## Agents

The Router's `TASK_MAP` has 9 entries — one per intent:

- `create_customer` → `Agents::CreateCustomerAgent`
- `update_customer` → `Agents::UpdateCustomerAgent`
- `find_customer` → `Agents::FindCustomerAgent` (read-only, single state)
- `queue_customer` → `Agents::QueueCustomerAgent`
- `walk_in_session` → `Agents::WalkInSessionAgent`
- `finish_session` → `Agents::FinishSessionAgent` (single state)
- `add_order` → `Agents::AddOrderAgent`
- `remove_order` → `Agents::RemoveOrderAgent`
- `issue_invoice` → `Agents::IssueInvoiceAgent`

Each agent follows the same state machine pattern: `:resolving →
:confirming → :done`, returning one of three shapes per turn:

- `{ reply:, agent_state: }` — mid-workflow, ask user
- `{ action:, params:, done: true, summary: }` — ready to execute
- `{ reply:, done: true, summary: }` — finished, no AR write

Confirmation is regex-matched in `Assistant::BaseAgent.affirmative?`
— never LLM-decided.

## Session state

The `assistant_chats.ai_session` JSONB column persists state between
turns. Shape is one of:

- `{}` — idle
- `{ active_agent:, agent_state: }` — mid single-intent
- `{ active_plan: { tasks:, current:, results:, awaiting_confirm: } }` — mid multi-intent

`Assistant::AI::SessionStore` is the only writer.

## See also

- Spec: `docs/superpowers/specs/2026-05-08-care-connect-v2-design.md`
- Plans: `docs/superpowers/plans/2026-05-*-care-connect-v2-*.md`
- ADR 0013: `docs/adr/0013-task-scoped-agent-architecture.md`
