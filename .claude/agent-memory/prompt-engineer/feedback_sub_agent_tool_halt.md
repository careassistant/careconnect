---
name: Terminal SubAgentTools must use handle_terminal_halt (inject+halt pattern)
description: Terminal SubAgentTools must inject an :assistant message into @chat before halting so the user sees the response; halt alone silences the user-facing reply. Logic is centralized in BaseTool#handle_terminal_halt.
type: feedback
---

`SubAgentTool#execute` wrappers that return a plain string on the success path cause the outer ChatAI loop to call `complete` again, re-entering Mistral-small's schema+tool-call generation — producing an infinite loop even when the sub-agent completed correctly.

**Confirmed instance:** `ConversationalSubAgentTool` caused an infinite loop on "report" — ChatAI correctly received the summary result but Mistral-small simultaneously committed to another `conversational_sub_agent` tool call in the same generation pass. Because `execute` returned a plain string (no halt), `handle_tool_calls` called `complete` again and the cycle repeated indefinitely.

**Why halt alone is not enough:**
`RubyLLM::Chat#handle_tool_calls` saves halt content as a `:tool` role message, not `:assistant`. Only `:assistant` messages satisfy the `after_commit :broadcast_to_account` condition in `Assistant::Message`. So calling `halt(content)` immediately stops the loop but the user sees nothing — ChatAI never generates a visible reply.

**The fix — inject + halt pattern:**
Before halting, create an `:assistant` message directly on the parent chat via `@chat.add_message`. This triggers the broadcast callback immediately without needing another `complete` cycle. Logic is centralized in `Assistant::BaseTool#handle_terminal_halt` (see `app/domains/assistant/ai_agents/assistant/base_tool.rb`). Full rationale in `doc/adr/0011-sub-agent-inject-halt-pattern.md`.

```ruby
# In execute, call:
handle_terminal_halt(sub_agent.ask(query))

# BaseTool#handle_terminal_halt does:
def handle_terminal_halt(response)
  content = response.is_a?(RubyLLM::Tool::Halt) ? response.content : response.content.to_json
  parsed  = JSON.parse(content) rescue {}

  if %w[done unfullfilled].include?(parsed["status"])
    @chat.add_message(role: :assistant, content: parsed["message"].presence || content, content_raw: parsed)
    halt(content)
  else
    content  # "need feedback" / "waiting confirmation" → keep loop alive
  end
end
```

**Which tools MUST use handle_terminal_halt (terminal steps):**
- `ConversationalSubAgentTool` — always single-step, never the first leg of a chain
- `Calendar::SubAgentTool` — always the last leg of multi-step workflows; nothing calls another sub-agent after Calendar returns
- `Commerce::SubAgentTool` — always single-step

**Which tools MUST NOT use halt (intermediate steps):**
- `Customer::SubAgentTool` — is the first leg of queue-by-name: Customer resolves code → ChatAI must continue to call Calendar. Halting here would stop the loop before the Calendar call.
- `Provider::SubAgentTool` — same reasoning; can be first leg of start-session with provider code resolution.

**How to apply:**
- On every new or modified SubAgentTool, ask: "Is this tool always the terminal step?" If yes, call `handle_terminal_halt(sub_agent.ask(query))`. If it can be a non-terminal leg in a multi-step workflow, return a plain string (no halt, no inject).
- The error rescue path always uses `halt` regardless (no inject needed — errors don't need to be user-visible as assistant messages).
