---
name: Assistant Domain Architecture
description: AI orchestration layer — ChatAI supervisor, 4 sub-agents, Chat persistence, loop prevention mechanisms, known bugs
type: project
---

The assistant domain is the AI orchestration layer. Key architectural facts:

- ChatAI (orchestrator) uses `mistral-small-latest`, ConversationalAgent uses `mistral-medium-2505`, all domain sub-agents use `mistral-small-latest`
- Sub-agent chats are persisted as `Assistant::Chat` children of the orchestrator chat (`parent_id` FK)
- `find_or_create_by!` reuses open chats by `(agent, account, parent)` — one open chat per agent class per user per parent
- `done`/`unfullfilled` = final is the primary loop prevention mechanism, injected by `BaseTool#sub_agent` via `replace: true`
- Context compaction infrastructure exists in `Chat` but is NOT wired up — no job or callback calls `compact!`
- `active(1)` enum state is defined but never set — dead state

**Known bugs:**
- `SendAvailableProductsServicesJob`: both `catalog_services` AND `catalog_products` query `Catalog::Service.available` — products block queries wrong model
- `SendBookingsTodayJob`: calls `account.current_tenant` which does not exist on Account — raises NoMethodError, WIP/broken
- `MessageLoadJob`: marked `# TODO: remove`, calls `account.messages` association that may not exist

**Known risks:**
- `ChatAskJob` does NOT call `organization.switch!` — relies on `Organization.current` being set by middleware; unsafe in worker context
- `ConversationalAgent` personality is evaluated at class load time (`Time.current.month`), not per-request — won't update at month boundary without restart
- `halt` used in `ConversationalSubAgentTool` but not in domain sub-agent tools — inconsistency

**Why:** Documented 2026-04-05 during full document-mode review of app/domains/assistant.
**How to apply:** Reference this when reviewing jobs, sub-agent routing, or loop prevention changes. The compaction gap is a high-value item to wire up.
