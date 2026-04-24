---
name: CareConnect Agent Architecture
description: Orchestrator + domain sub-agent structure, tool contracts, status enum, and key prompt engineering constraints discovered during audit
type: project
---

ChatAI (mistral-small-latest) is the supervisory orchestrator with 7 tools: PlannerTool, RetryPlanTool, ConversationalSubAgentTool, Provider::SubAgentTool, Customer::SubAgentTool, Calendar::SubAgentTool, Commerce::SubAgentTool.

Sub-agents also run on mistral-small-latest (Calendar, Customer, Provider, Commerce). ConversationalAgent uses mistral-medium-2505.

Status enum shared across all agents: idle | need feedback | waiting confirmation | unfullfilled | done

**Transient data resolution pattern (implemented):**
Three TOON blocks are injected at session start via `TransientInstructions::ApplySystemPrompt`:
- `available_providers_today` — provider name + provider_code
- `customer_waiting_list` — customer name + customer_code + queue_id
- `customer_in_session_list` — customer name + customer_code + queue_id

Resolution hierarchy (applied in this order, soonest wins):
1. Code present in user message → use directly (CODE-AS-LABEL RULE)
2. Code/ID found unambiguously in transient TOON block → use directly, skip sub-agent
3. Ambiguous match or not found → call sub-agent as before

Queue ID for start-session comes from `customer_waiting_list`; for finish-session from `customer_in_session_list`. Both pass the queue_id directly in the Calendar query string (e.g. "start session WW9iE"). "new" keyword bypasses customer transient lookup entirely.

**Known orchestrator prompt bugs (ChatAI):**
- Walk-in trigger (lines 147–153) is condition-based (no Queue ID + no Customer code), not keyword-based. "Enqueue" with a Provider code has the same structural signature as a walk-in and misfires it. Fix: require BOTH "start" AND "session" keywords to be present.
- No "Queue-only" named workflow exists for "enqueue/queue without start session" + Provider code combos. The model has no named path to match and falls through to walk-in.
- Professional name/title (e.g. "Rep. Verda Quitzon") can be misread as the service description in the walk-in template `"Queue [customer_code] and immediately start a [service] session"`. Fix: add disambiguation note in walk-in step 1.
- Calendar::ChatAgent walk-in has a race: queue and start_session called in the same turn with a fabricated Queue ID. Needs sequential enforcement (queue first, then use returned ID for start_session). This is a separate Calendar sub-agent fix.

**Key tool contract facts discovered during audit:**
- `AddLineItem` tool always returns `status: :unfullfilled` even on success (Ruby bug: success path uses halt with :unfullfilled). Prompt says "copy status verbatim" which will surface the wrong status to users.
- `FinalizeCheckout` tool also always returns `status: :unfullfilled` even on success (same bug).
- `VoidOrder` tool also returns `status: :unfullfilled` even on success.
- Customer::SubAgentTool does NOT use `handle_terminal_halt` — it returns raw JSON. Calendar and Commerce SubAgentTools DO use it (inject-then-halt pattern per ADR-0011).
- `WaitingList` tool has a bug: rescue references `profile_code` which is not defined — will raise NameError on RecordNotFound.
- Commerce ChatAgent prompt instructs to relay tool result "verbatim" but tools return JSON blobs, not human strings.
- `query_state` param on all SubAgentTools has no `required: true` — LLM can omit it.

**Why:** These facts shape every prompt improvement recommendation — especially around status passthrough and tool failure handling.

**How to apply:** When writing or refining agent prompts, verify tool return shapes in the actual Ruby files before writing passthrough instructions.
