# Walk-in Start Session Design

**Date:** 2026-04-19
**Status:** Approved

## Problem

When a user says "start haircut session juan" and Juan is not in the waiting list, the system returns `unfullfilled`. The expected behavior is to treat this as a walk-in: find or create the customer, queue them, and start the session immediately — no confirmation required.

## Context

### UI message format

The UI generates structured start-session messages with explicit hash-prefixed codes:

- `"start a Haircut session with Joey #3Y9iM"` — queue ID present
- `"start a Haircut session with Joey #3Y9iM for Oswaldo Metz, CPA #P9NXV"` — queue ID + pro code

Free-text messages from the user ("start haircut session juan") never contain `#XXXXXX` codes. This distinction is the reliable fast-path gate.

### MoE routing issue

`IntentRouter` classifies "start session" intents as `:calendar` with high confidence and routes directly to `Calendar::SubAgentTool`, bypassing `Assistant::ChatAI` entirely. Any walk-in logic added only to the `ChatAI` prompt would never be reached for these messages.

## Solution

Three components, no new files or tools.

### 1. `IntentRouter` — code change

Add a `calendar_walk_in?` guard inside `routed?`. When the message looks like a start-session request but contains no `#XXXXXX` code, return false — falling through to `ChatAI`.

```ruby
# in routed?
return false if calendar_walk_in?

def calendar_walk_in?
  @classification&.domain == :calendar &&
    @message.match?(/\bstart\b.+\bsession\b/i) &&
    !@message.match?(/#[A-Za-z0-9]{4,}/)
end
```

**Routing outcomes:**

| Message | Has `#code` | Routes to |
|---|---|---|
| "start a Haircut session with Joey #3Y9iM" | yes | Calendar (fast path) |
| "start haircut session juan" | no | ChatAI (walk-in) |

### 2. `ChatAI` instructions — prompt change

Add a "Walk-in start session" workflow section after the existing "Start-session workflow" block.

**Trigger:** user says "start [service] session [name]" with no `#QUEUEID` in the message and no customer code known from conversation history.

**Steps:**
1. Call the Customer sub-agent: `"Find Customer [name]. If not found, create a new Customer with the name [name]."` — `query_state: "initialise"`.
2. When Customer sub-agent returns `"done"` with a code, immediately call the Calendar sub-agent: `"Queue [code] and immediately start a [service] session."` — `query_state: "initialise"`.
3. Follow the same state-forwarding rules as the queue-by-name workflow for `"need feedback"` / `"waiting confirmation"` states from the Customer sub-agent.

### 3. `Calendar::ChatAgent` instructions — prompt change

Add a "Walk-in queue-and-start" procedure after the existing "Starting a session procedure" block.

**Trigger:** instruction says "Queue [code] and immediately start a [service] session."

**Steps:**
1. Call the Queue tool with the customer code — record the `queue_id` from the result.
2. Immediately call StartSession with that `queue_id` and the service description.
3. Return the StartSession result as status `"done"`.
4. Do NOT ask for confirmation between steps. Do NOT return to the user between queue and start.

## Data flow

```
User: "start haircut session juan"

IntentRouter: no #code → calendar_walk_in? → routed? = false
  → ChatAI.ask(message)
    → walk-in workflow triggered
    → Customer sub-agent: "Find juan. If not found, create."
      → returns done + C-XXXXX
    → Calendar sub-agent: "Queue C-XXXXX and immediately start a haircut session."
      → Queue(C-XXXXX) → queue_id returned
      → StartSession(queue_id, "haircut")
      → returns done + session toon
    → ChatAI returns Calendar's response
```

## Error handling

| Situation | Behavior |
|---|---|
| Customer name ambiguous (multiple matches) | Customer sub-agent returns `"need feedback"` — user disambiguates, flow continues |
| Customer does not exist | Customer sub-agent creates them → returns code → walk-in continues |
| No provider available | StartSession returns `unfullfilled` — user informed |
| Queue fails | Calendar returns `unfullfilled` from Queue tool |

## Files changed

| File | Change |
|---|---|
| `app/domains/assistant/ai_agents/assistant/intent_router.rb` | Add `calendar_walk_in?` guard in `routed?` |
| `app/domains/assistant/ai_agents/assistant/chat_ai.rb` | Add walk-in start session workflow to instructions |
| `app/domains/calendar/ai_agents/calendar/chat_agent.rb` | Add queue-and-start procedure to instructions |

No changes to: `chat_ask_job.rb`, `IntentClassifier`, `DomainCentroids`, any tool classes.
