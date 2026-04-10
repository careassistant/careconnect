---
name: SubAgentTool must use halt on success path
description: Commerce::SubAgentTool (and any new sub-agent wrapper) must call halt() on the success path, not just return the string, so the outer ChatAI loop terminates
type: feedback
---

`Commerce::SubAgentTool#execute` originally returned `(response.content.to_json)` on the success path without `halt`. This meant the outer `ChatAI` loop received a plain string tool result and called `complete` again, potentially re-invoking the Commerce sub-agent.

**Why:** The `RubyLLM::Chat#complete` loop only stops when the LLM produces a response with no tool calls OR when a tool returns a `Tool::Halt`. A plain string return from a wrapper tool is not a halt — the outer loop continues.

**How to apply:**
- All `SubAgentTool#execute` success paths must use `halt(response.content.to_json)`, not just `response.content.to_json`.
- The error rescue path already uses `halt` — the success path must match.
- Check: `Calendar::SubAgentTool` and `ConversationalSubAgentTool` also do NOT use halt on success as of the Commerce fix session — they may exhibit the same bug if their inner agents return after a tool failure.
- When creating new domain sub-agent wrappers, always use `halt` on the success path.
