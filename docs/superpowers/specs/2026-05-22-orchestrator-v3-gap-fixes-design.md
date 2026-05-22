# Orchestrator v3 — Dispatch/Actor gap fixes

**Date:** 2026-05-22
**Branch:** `care-connect-v3-agent`
**Touches:**
- `app/domains/assistant/services/assistant/orchestrator.rb`
- `app/domains/assistant/services/assistant/dispatch_agent.rb`
- `app/domains/assistant/services/assistant/actor_agent.rb`
- `app/domains/assistant/services/assistant/tool_registry.rb`
- `app/domains/assistant/services/assistant/session_store.rb`
- `app/domains/assistant/models/assistant/chat.rb`
- `app/domains/assistant/services/assistant/parsed_dispatch_response.rb` (new)
- `app/domains/assistant/ARCHITECTURE.md`
- `spec/domains/assistant/orchestrator_flows_spec.rb`

---

## 1. Background

The newly-introduced `Orchestrator#call` splits a turn into two stages:

1. **DispatchAgent** (DeepSeek) — gathers requirements, produces a structured JSON
   payload `{status, prompt, confirmation_message}`.
2. **ActorAgent** (Mistral Small) — when dispatch returns `status: "done"`,
   executes the dispatched prompt against the tool plane.

The shape mirrors OpenClaude's Coordinator mode. The current implementation has
eight gaps surfaced in the comparison analysis against `Orchestrator#call2` (the
single-agent v3 baseline) and `docs/OPEN_CLAUDE_ARCHITECTURE.md`:

| # | Gap | Severity |
|---|---|---|
| 1 | Confirm gate computed but never applied to ActorAgent's tool set | safety |
| 2 | DispatchAgent's `tools do` block contradicts its "you do NOT call any tools" instruction | correctness |
| 3 | Non-`done` dispatch responses broadcast raw JSON to staff | UX |
| 4 | `response.content['status']` assumes Hash with string keys; no defensive parsing | correctness |
| 5 | Dispatch child chat never closes; history accumulates unbounded | lifecycle |
| 6 | Pending state double-tracked between `ai_session.pending_action` and the open dispatch chat | correctness |
| 7 | Negative ("no") short-circuit doesn't close the open dispatch chat | lifecycle |
| 8 | `gate` is computed in `#call` and threaded only into a broken `update_pending` | safety |
| 9 | ActorAgent's tool list is the full category, not the dispatch-named subset | defense-in-depth |
| 11 | DispatchAgent can loop indefinitely on `status: "pending"` | resilience |

Gap 10 (Mistral on ActorAgent) is intentionally omitted from the table — it is
deferred and tracked as a monitoring concern rather than a fix in this round.
See §10.

## 2. Goals

- Restore code-enforced write safety equivalent to (or stronger than) `call2`'s
  regex gate.
- Make dispatch/actor lifecycle deterministic — each request/confirm/execute
  cycle is one dispatch chat that closes when the cycle ends.
- Eliminate the dual-tracked pending state. Open dispatch chat IS the pending.
- Ensure staff never sees raw JSON. Only the parent chat broadcasts; the
  orchestrator explicitly writes user-facing content to the parent.
- Defensive parsing of dispatch's structured output. Bad/malformed payloads
  degrade safely to "ask for clarification."
- Constrain ActorAgent's callable tools to exactly what dispatch named, intersected with the category whitelist and gate.
- Cap dispatch loops at 10 user turns; force a fallback on overrun.

## 3. Non-goals

- Swapping ActorAgent off Mistral Small. (Tracked separately as Gap 10.)
- Adding agent memory persistence, streaming, fork-subagents, or filesystem-discovered agents from OpenClaude.
- Migrating away from `ai_session` JSONB column. Writes stop; column stays for compatibility, cleanup deferred.

## 4. Design

### 4.1 Locked decisions

| # | Area | Choice |
|---|---|---|
| A | DispatchAgent callable tools | Read-only subset (`ToolRegistry.for(...).select(&:read?)`) + full 14-tool catalog embedded in prompt |
| B | Code-enforced write safety | Two-turn invariant: prior dispatch `status: "confirmation"` AND current user message matches `ConfirmGate.affirmative?` |
| C | Dispatch chat lifecycle | Close on `status: "done"` AND on confirmation rejection |
| D | Pending source of truth | Open dispatch chat only — remove `ai_session.pending_action` writes |
| E | Model assignments | DeepSeek (Dispatch) + Mistral Small (Actor) — unchanged from current |
| F | Actor tool whitelist | Dispatch JSON adds `tool_names`; Orchestrator intersects with category + gate |
| G | Broadcast UX | Only parent chats broadcast (already in place). Orchestrator explicitly writes friendly content to parent via `parent.add_message(role: :assistant, content:)` |
| H | Iteration cap | 10 user-turn cap on dispatch; over cap → forced fallback + close |

### 4.2 Pipeline (new `Orchestrator#call`)

```ruby
def call(chat:, message:)
  ActiveRecord::Base.transaction do
    return cancel(chat) if ConfirmGate.negative?(message) && dispatch_open?(chat)

    category = resolve_category(chat, message)
    return out_of_scope(chat) if category == :out_of_scope

    gate          = ConfirmGate.evaluate(chat, message)
    chat_dispatch = resolve_chat_dispatch(chat, category)

    return iteration_cap(chat, chat_dispatch) if dispatch_user_turns(chat_dispatch) >= MAX_DISPATCH_TURNS

    prior_status  = previous_dispatch_status(chat_dispatch)  # "confirmation" | nil
    dispatch_resp = chat_dispatch.ask(message)               # child chat, no broadcast
    parsed        = ParsedDispatchResponse.from(dispatch_resp)

    case parsed.status
    when "done"
      allowed = compute_allowed_writes(named: parsed.tool_names, category: category, gate: gate, prior_status: prior_status)
      actor_chat = ActorAgent.create_agent!(parent: chat, category: category, tool_whitelist: allowed)
      actor_resp = actor_chat.ask(parsed.prompt)             # child chat, no broadcast
      actor_chat.status_closed!
      chat_dispatch.status_closed!
      chat.add_message(role: :assistant, content: actor_resp.content)
    when "confirmation", "pending"
      chat.add_message(role: :assistant, content: parsed.confirmation_message)
    else
      # parse failure / unknown status — degrade to clarification
      chat.add_message(role: :assistant, content: PARSE_FAILURE_REPLY)
    end
  end
end
```

Helper semantics:

```ruby
def cancel(chat)
  close_dispatch!(chat)
  chat.add_message(role: :assistant, content: NEGATIVE_REPLY)
end

def out_of_scope(chat)
  close_dispatch!(chat)
  chat.add_message(role: :assistant, content: PromptBuilder::OUT_OF_SCOPE_REPLY)
end

def iteration_cap(chat, chat_dispatch)
  chat_dispatch.status_closed!
  chat.add_message(role: :assistant, content: ITERATION_CAP_REPLY)
end

def dispatch_open?(chat)
  chat.children.status_open.where(agent: DispatchAgent.name).exists?
end

def close_dispatch!(chat)
  chat.children.status_open.where(agent: DispatchAgent.name).each(&:status_closed!)
end

def dispatch_user_turns(chat_dispatch)
  chat_dispatch.messages.where(role: :user).count
end

def previous_dispatch_status(chat_dispatch)
  msg = chat_dispatch.messages.where(role: :assistant).order(:created_at).last
  return nil unless msg

  parsed = ParsedDispatchResponse.from_content(msg.content)
  parsed.status if %w[confirmation pending done].include?(parsed.status)
end

def compute_allowed_writes(named:, category:, gate:, prior_status:)
  full = Assistant::ToolRegistry.for(category: category, gate: :open)
  named_set = full.select { |tc| Array(named).include?(tc.tool_name) }
  return named_set.reject(&:write?) unless prior_status == "confirmation" && gate == :open

  named_set
end
```

### 4.3 `ParsedDispatchResponse`

A frozen Struct in `app/domains/assistant/services/assistant/parsed_dispatch_response.rb`:

```ruby
ParsedDispatchResponse = Struct.new(:status, :confirmation_message, :prompt, :tool_names) do
  EMPTY = new(nil, nil, nil, []).freeze

  def self.from(response)
    from_content(response&.content)
  end

  def self.from_content(content)
    raw = case content
          when Hash   then content
          when String then safe_parse(content)
          else nil
          end
    return EMPTY unless raw.is_a?(Hash)

    h = raw.with_indifferent_access
    new(
      h["status"].presence,
      h["confirmation_message"].to_s,
      h["prompt"].to_s,
      Array(h["tool_names"]).map(&:to_s)
    )
  end

  def self.safe_parse(string)
    JSON.parse(string)
  rescue JSON::ParserError
    nil
  end
end
```

`from(nil)`/`from(<bad>)` returns `EMPTY` whose `status` is `nil` — falls through to the `else` branch in `#call`, which broadcasts `PARSE_FAILURE_REPLY` (e.g. *"I didn't catch that — could you restate the request?"*).

### 4.4 DispatchAgent changes

1. Add `tool_names` to schema:

   ```ruby
   schema do
     string :status, description: "status: pending, confirmation, done"
     string :prompt, description: "LLM Prompt"
     string :confirmation_message, description: "confirmation message"
     array  :tool_names, of: :string, description: "Tools ActorAgent should be allowed to call"
   end
   ```

2. Restrict callable tools to reads:

   ```ruby
   tools do
     Assistant::ToolRegistry.for(category: category, gate: :open).select(&:read?)
   end
   ```

3. Prompt updates:
   - Remove the line "You do NOT call any tools."
   - Add a "You may call READ tools (find_*, list_*, count_*, orders_summary_today) to gather facts. WRITE tools can only be executed by ActorAgent."
   - Add a "Tool catalog" section auto-generated from `Assistant::ToolRegistry::TOOL_CLASSES` at boot — `<name> — <read|write> — <description>`, one per line.
   - Update the "Building the ActorAgent prompt" section: ALSO populate `tool_names` with the exact tool names ActorAgent will need.
   - Update Examples 3, 4, 6, and 7 (every example whose `status` is `"done"`) to include `tool_names`. Examples whose status is `"pending"` or `"confirmation"` may omit it (or emit `[]`).

### 4.5 ActorAgent changes

1. Accept the whitelist as an input:

   ```ruby
   inputs :category, :tool_whitelist
   ```

2. Filter callable tools:

   ```ruby
   tools do
     tool_whitelist  # array of Tool classes, already gate-checked by Orchestrator
   end
   ```

3. No prompt change. Actor's narration semantics stay as-is.

### 4.6 Chat / lifecycle

`Assistant::Chat` already has `belongs_to :parent`, `has_many :children`,
`status_open`/`status_closed!`, and parent-only auto-broadcast. The new design
relies on these; no model changes expected. If the `agent` column is missing
the index `where(agent: ...)` filter relies on, add one (verify during
implementation).

### 4.7 SessionStore

`SessionStore.pending?(chat)` is rewritten to query the dispatch child:

```ruby
def self.pending?(chat)
  chat.children.status_open.where(agent: DispatchAgent.name).exists?
end
```

`SessionStore.set_pending` / `SessionStore.clear_pending` become no-ops (or are
removed in this PR). `Orchestrator#update_pending`, `#pending_summary`,
`#pending_category` are deleted. `ai_session.pending_action` is no longer
written.

### 4.8 Constants

```ruby
MAX_DISPATCH_TURNS  = 10
NEGATIVE_REPLY      = "Okay, cancelled."
ITERATION_CAP_REPLY = "I'm having trouble narrowing this down — could you restate the request?"
PARSE_FAILURE_REPLY = "I didn't catch that — could you restate the request?"
```

### 4.9 Removed

- `Orchestrator#call2` and its helpers
- `Orchestrator#update_pending`, `#write_tool_fired?`, `#extract_tool_calls`, `#extract_tool_name`, `#pending_summary`, `#pending_category`
- `OrchestratorAgent` (file deleted — no longer referenced)
- `SessionStore.set_pending`, `SessionStore.clear_pending` (only if `git grep` confirms no other callers)
- `Assistant::Broadcaster.push` callers in Orchestrator (negative + out-of-scope paths); the `Broadcaster` module itself stays only if other callers remain. Verify before deletion.

## 5. Gap → fix traceability

| Gap | Fix location |
|---|---|
| 1 — gate bypassed | `compute_allowed_writes` (§4.2) |
| 2 — dispatch tool contradiction | DispatchAgent reads-only + catalog (§4.4) |
| 3 — raw JSON broadcast | Parent-only broadcast (existing) + Orchestrator `parent.add_message` (§4.2) |
| 4 — stringly-typed access | `ParsedDispatchResponse` (§4.3) |
| 5 — dispatch never closes | `chat_dispatch.status_closed!` after done (§4.2) |
| 6 — double-tracked pending | Remove `ai_session.pending_action` writes, rewrite `SessionStore.pending?` (§4.7) |
| 7 — "no" doesn't reset | `cancel(chat)` closes dispatch (§4.2) |
| 8 — `gate` unused | `gate` flows into `compute_allowed_writes` (§4.2) |
| 9 — actor tool whitelist | Dispatch emits `tool_names`; Orchestrator constructs whitelist (§4.5) |
| 11 — infinite loop | `MAX_DISPATCH_TURNS` (§4.2, §4.8) |

## 6. Testing

### 6.1 Existing `spec/domains/assistant/orchestrator_flows_spec.rb`

All seven existing scenarios already exercise the 2-turn confirm flow. They
should continue to pass with the new pipeline, BUT they currently assert
`Assistant::SessionStore.pending?(chat.reload)` after each turn. The semantics
of that method change (now backed by open dispatch chat) so assertions remain
valid in meaning — verify cassettes still replay or rerecord.

Adjustments expected:
- `Assistant::SessionStore.pending?(chat)` will read from `chat.children.status_open` rather than `ai_session.pending_action`. Same boolean, different backing store.
- Cassettes may need rerecord — DispatchAgent prompt changes (tool catalog, `tool_names` in schema) shift the request body.

### 6.2 New end-to-end scenarios (additions to `orchestrator_flows_spec.rb`)

Add the following describe blocks under the same spec file. Tag them `:mistral, :deepseek`.

**Safety invariant — bypass attempt:**
> Staff sends "yes" with no prior confirmation pending. Asserts no write tool fires,
> dispatch chat is closed/fresh, and the user-facing reply does NOT execute an
> action. This is the regression test for Gap 1.

**Dispatch cancellation:**
> First turn opens a confirmation. Second turn "no". Asserts dispatch child chat is closed,
> no Calendar::Event created, reply is "Okay, cancelled." This is the regression test for Gap 7.

**Parse failure fallback:**
> Stub `ParsedDispatchResponse.from` (or directly stub `chat_dispatch.ask` to return
> a Response whose content is non-JSON). Asserts orchestrator broadcasts
> `PARSE_FAILURE_REPLY` and does not crash. This is the regression test for Gap 4.

**Iteration cap:**
> Drive dispatch chat to ≥10 user-turns by direct AR creation, then invoke `Orchestrator.call`.
> Asserts dispatch chat is closed and parent receives `ITERATION_CAP_REPLY`. Regression for Gap 11.

**Actor tool whitelist:**
> Two-turn happy path (e.g. "queue Carl" → "yes"). After turn 1, inspect the dispatch
> child chat's last assistant message — parse its content and assert `tool_names` is
> populated with the expected tools (e.g. `["queue_customer"]`). After turn 2, the
> actor chat fires only those named tools. Regression for Gap 9.

**Dispatch closes on done:**
> Two-turn happy path. After turn 2, assert `chat.children.where(agent: "Assistant::DispatchAgent").last.status` is `closed`. Regression for Gap 5.

### 6.3 Unit specs (new)

- `spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb` — covers Hash with string keys, Hash with symbol keys, valid JSON string, invalid string, nil response, missing fields, malformed `tool_names`.
- `spec/domains/assistant/services/assistant/orchestrator_spec.rb` — unit test for `compute_allowed_writes`: write tools stripped unless both invariants hold; reads always pass through.

## 7. Documentation updates

`app/domains/assistant/ARCHITECTURE.md` is updated to describe the two-agent pipeline:

- Replace the v3 Layers diagram with the dispatch→actor flow.
- Update the Modules table: add `DispatchAgent`, `ActorAgent`, `ParsedDispatchResponse`, `BaseAgent` concern; remove `OrchestratorAgent`; note `SessionStore.pending?` is backed by dispatch-child-chat existence.
- Update "Session state" section: `ai_session.pending_action` is deprecated; pending lives in `chat.children.status_open.where(agent: DispatchAgent.name)`.
- Add a "Safety invariants" subsection documenting the two-turn rule + parent-only broadcast.

CLAUDE.md (root) is updated to reflect the dispatch/actor split (currently
describes the single-agent `OrchestratorAgent`).

## 8. Rollout

Single PR. No feature flag — `call2` is removed in the same commit. Tests must
pass before merge. Cassette rerecord likely required for the existing
orchestrator flows spec because the DispatchAgent prompt body changes.

## 9. Open questions (to resolve during implementation)

- Verify the tool-name accessor used by `compute_allowed_writes`. The
  intersection in §4.2 uses `tc.tool_name`, but the actual accessor may be
  `.name`, `RubyLLM::Tool.tool_name`, or the symbol key in
  `Assistant::ToolRegistry::TOOL_CLASSES`. Pick the canonical one during
  implementation and use it consistently.
- Verify `agent` column index exists for `chat.children.where(agent: ...)` filter
  performance.
- Verify whether `chat.ask` runs internal transactions that would conflict
  with our outer `ActiveRecord::Base.transaction` wrap. If yes, prefer
  the existing `ActiveRecord::Base.transaction(requires_new: false)` default
  (savepoint nesting is fine) but document the constraint.

## 10. Out of scope (future)

- Gap 10 — swap ActorAgent to DeepSeek. Re-measure once Mistral Small's tool-use is observed under the new whitelist.
- Streaming responses, fork subagents, agent memory persistence (OpenClaude features).
- Audit hook for dispatch→actor handoff (currently logged via chat messages; structured handoff record deferred).
