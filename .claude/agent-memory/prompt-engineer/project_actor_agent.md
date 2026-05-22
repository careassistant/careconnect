---
name: actor-agent-prompt-patterns
description: ActorAgent (v3 pipeline, mistral-small-latest) prompt design — tool chain gaps, Mistral loop failure modes, and narration conventions
type: project
---

ActorAgent is the executor stage of a two-agent pipeline (DispatchAgent → ActorAgent). It runs on mistral-small-latest and receives a `dispatched_prompt` containing fully-resolved instructions. It must not ask questions or re-confirm.

**Critical tool-layer gap (as of 2026-05-22):**
`queue_customer` does NOT return `event_id` in its success payload — it returns `{customer_code, provider_code, queue_position, summary}`. `list_queue` also does not expose `event_id`. `start_queued_session` requires an integer `event_id`. The two-step session-start chain (queue_customer → start_queued_session) documented in DispatchAgent Example 3 and the ActorAgent brief is **broken at the data-passing layer** until `queue_customer` is updated to return `event_id` in its success hash.

Workaround: DispatchAgent must supply a known `event_id` (when the customer is already queued) so ActorAgent can call `start_queued_session` directly. For new walk-ins, no workaround is possible in the prompt — the tool must be fixed.

**Mistral-small loop failure mode (from [[mistral-small-tool-loop]]):**
Use concrete per-procedure examples for both success and failure paths. Do NOT use abstract "after any tool result: stop" meta-rules. Name the specific tool not to call next. State intermediate statuses (e.g., queue_position) as correct and terminal.

**Why:** These facts are non-obvious from reading the file; they require cross-referencing tool return shapes.

**How to apply:** Any future ActorAgent prompt revision must account for the queue_customer → event_id gap, and must use grounded examples per procedure for Mistral-small.
