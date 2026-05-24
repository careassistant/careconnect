# ADR 0011: SubAgentTool Inject-then-Halt Pattern

> **Status: superseded** by `docs/adr/0013-task-scoped-agent-architecture.md`.
> The SubAgentTool inject-then-halt pattern only applied to the v1
> supervisor (`Assistant::ChatAI` + `*::SubAgentTool`). All of those
> classes were removed in the Phase 9 sunset (2026-05-16). v2's
> `Assistant::AI::Router` uses a different mechanism — deterministic
> state-machine agents with the `done:` return shape replacing
> inject-halt.

**Status:** Accepted  
**Date:** 2026-04-12  
**Domain:** `app/domains/assistant/ai_agents/`

---

## Context

The multi-agent orchestration layer uses `Assistant::ChatAI` as a supervisor that delegates to domain sub-agents via SubAgentTools. Each SubAgentTool wraps a `ChatAgent` (an `Assistant::Chat` child record) and calls `sub_agent.ask(query)` to process the user's request.

Two problems emerged with the naive implementation:

### Problem 1 — Infinite Loop on Plain String Return

When a terminal SubAgentTool returns a plain string (no halt), `RubyLLM::Chat#handle_tool_calls` calls `complete` again on the ChatAI supervisor. With `mistral-small-latest`, the next completion simultaneously generates a schema response AND a new tool call in the same forward pass — the token generation commits before any stop rule is evaluated. This causes ChatAI to call the same SubAgentTool again, receive the result again, and loop indefinitely.

**Confirmed instance:** Typing "report" caused `ConversationalSubAgentTool` to be called in an infinite loop. ChatAI received the correct summary but Mistral simultaneously committed to calling `conversational_sub_agent` again. Because `execute` returned a plain string, `handle_tool_calls` called `complete`, which called the tool again, forever.

**Attempted fix:** Call `halt(content)` to stop the loop. `handle_tool_calls` returns early when it receives a `Tool::Halt` object — `complete` never fires.

### Problem 2 — halt() Silences the User Reply

`RubyLLM::Chat#handle_tool_calls` saves halt content as a **`:tool` role message** (not `:assistant`). `Assistant::Message` only broadcasts to the user for `:assistant` messages:

```ruby
after_commit :broadcast_to_account, if: [:assistant?, :text_present?, :parent_chat?]
```

So `halt(content)` stops the loop but the user sees nothing — no response is ever delivered.

---

## Decision

**Inject an `:assistant` message into the parent chat before halting.**

Before calling `halt`, create an `Assistant::Message` with `role: :assistant` directly on `@chat` (the parent/orchestrator chat) via `@chat.add_message`. This is a plain ActiveRecord insert that:

1. Satisfies all three broadcast conditions (`assistant?`, `text_present?`, `parent_chat?`)
2. Triggers `after_commit :broadcast_to_account` immediately
3. Delivers the response to the user without requiring another LLM `complete` cycle

Then call `halt(content)` to stop the ChatAI loop.

```
sub_agent.ask(query)
    │
    ▼
status == "done" or "unfullfilled"
    │
    ├──► @chat.add_message(role: :assistant, content: parsed["message"])
    │         └── triggers after_commit → ChatChannel.broadcast_to → user sees reply
    │
    └──► halt(content)
              └── Tool::Halt returned → handle_tool_calls exits early → loop stops
```

This logic is extracted into `Assistant::BaseTool#handle_terminal_halt_response` so all terminal SubAgentTools share the same implementation.

---

## Implementation

### `Assistant::BaseTool#handle_terminal_halt_response`

```ruby
def handle_terminal_halt_response(response)
  content = response.is_a?(RubyLLM::Tool::Halt) ? response.content : response.content.to_json

  parsed = begin
    JSON.parse(content)
  rescue
    {}
  end

  if %w[done unfullfilled].include?(parsed["status"])
    @chat.add_message(role: :assistant, content: parsed["message"].presence || content, content_raw: parsed)
    halt(content)
  else
    content  # "need feedback" / "waiting confirmation" → keep loop alive for user reply
  end
end
```

### Terminal SubAgentTools (use inject+halt)

| Tool | Reason |
|---|---|
| `Calendar::SubAgentTool` | Always the last leg — nothing chains after Calendar |
| `Commerce::SubAgentTool` | Always single-step — Commerce is never part of a chain |
| `ConversationalSubAgentTool` | Always single-step — never a first leg |

### Intermediate SubAgentTools (plain return, NO halt)

| Tool | Reason |
|---|---|
| `Customer::SubAgentTool` | First leg of queue-by-name: Customer resolves code → ChatAI chains to Calendar |
| `Provider::SubAgentTool` | First leg of start-session: Provider resolves code → ChatAI chains to Calendar |

**Decision rule:** "Is this SubAgentTool always the last sub-agent called in a turn?" If yes → `handle_terminal_halt_response`. If it can be followed by another sub-agent call → return plain string only.

---

## Consequences

### Positive
- Eliminates the infinite loop caused by Mistral-small's concurrent schema+tool-call generation
- User always sees the sub-agent's response — no silent halts
- Single `complete` cycle per user message on the happy path (sub-agent LLM call only, no supervisor relay call)
- Logic centralized in `BaseTool#handle_terminal_halt_response` — one place to change

### Negative
- The injected `:assistant` message is created outside the normal ruby_llm persistence flow — it has no `input_tokens`/`output_tokens` tracking and no model association
- The injected message appears in ChatAI's context window on subsequent turns as if ChatAI itself generated it (semantically correct but technically was created by the SubAgentTool)

### Neutral
- `halt(content)` return value (`Tool::Halt` object) is irrelevant when called from `MoE::IntentRouter` outside the tool loop — it is safely discarded

---

## Alternatives Considered

### Two-call pattern (previously implemented, now replaced)
Cache the sub-agent result in `@done_result`. First call: return plain string → `complete` fires → ChatAI generates a visible relay message. Second call: `@done_result` present → halt. **Rejected:** Required two LLM `complete` calls per interaction (extra latency + cost). Also relied on Mistral re-calling the tool, which was the root cause of the loop.

### `tool_choice: :none`
After the first tool result, set `tool_choice: :none` on the orchestrator chat to prevent Mistral from generating a second tool call. **Rejected:** The `:none` choice is not auto-reset after completion (`forced_tool_choice?` returns false for `:none`), so it would persist across all future user messages until manually reset. No clean hook for this reset exists.

### Re-associating sub-agent assistant message
Update the sub-agent's last `:assistant` message's `assistant_chat_id` to point to the parent chat. **Rejected:** More invasive than injecting a new message; risks confusing the ruby_llm message replay logic during `to_llm` reconstruction.
