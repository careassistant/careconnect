# DispatchAgent — structured `options` field

**Date:** 2026-05-23
**Branch:** `care-connect-v3-agent`
**Touches:**
- `app/domains/assistant/services/assistant/dispatch_agent.rb`
- `app/domains/assistant/services/assistant/parsed_dispatch_response.rb`
- `spec/domains/assistant/services/assistant/parsed_dispatch_response_spec.rb`
- `spec/domains/assistant/orchestrator_flows_spec.rb`

---

## 1. Background

`DispatchAgent` currently emits choice menus as **inline numbered text** inside `confirmation_message`. The pattern lives in the "Provider busy" rule:

> "(1) queue for the named provider anyway\n(2) queue for the next available\n(3) cancel"

Staff replies with a bare digit; the next dispatch turn reads the digit and decides. This works for the LLM ↔ LLM loop but exposes nothing structured to:

- the chat UI (no way to render buttons)
- downstream tooling (no way to short-circuit or instrument picks)
- customer disambiguation (today, when `find_customer` returns multiple matches, the prompt has no guidance — the LLM picks arbitrarily)

This spec adds an `options` field to the dispatch response so the choice menu is **first-class data** alongside the prose narration, while preserving the inline text for plain-text channels (Messenger, console).

## 2. Goals

- Add `options: Array<{label, value}>` to DispatchAgent's structured-output JSON schema.
- Migrate the existing busy-provider rule to populate `options` (and keep the numbered inline text).
- Add a new "Customer disambiguation" rule using `options` for ambiguous `find_customer` matches.
- Defensive parsing via `ParsedDispatchResponse`.
- Zero orchestrator control-flow change — pick interpretation continues through conversation history (the LLM reads the dispatch chat history + current user message and decides).
- Instruct DispatchAgent to use GitHub-flavored markdown in `confirmation_message` when it adds clarity (bold codes, numbered lists for menus, tables for tabular data) so UI clients render richly while plain-text channels still display the source text.

## 3. Non-goals

- Persisting `options` as a column on `Assistant::Message` for UI broadcast. Deferred until a UI client actually wants to render buttons. Until then, options is server-side metadata in the dispatch child's `content_raw`.
- New status value (`choose`). Options coexists with existing `pending` / `confirmation` — not a new state.
- Orchestrator-side pick resolution. The LLM remains the pick interpreter (current behavior).
- Renderer abstraction for plain-text channels. The LLM writes the inline numbered text directly in `confirmation_message` — single source of truth.

## 4. Design

### 4.1 Locked decisions

| # | Area | Choice |
|---|---|---|
| A | Option shape | `{label: String, value: String}` |
| B | When options appears | With `status: pending` or `status: confirmation` only; empty/omitted on `auto` / `done` |
| C | Plain-text rendering | The LLM writes the numbered menu inline in `confirmation_message` — must match the options list. UI may render buttons from `options` and ignore the inline text; plain-text channels just show `confirmation_message`. |
| D | Pick interpretation | Conversation-history based (existing pattern). No orchestrator change. |
| E | Migration scope | Busy-provider rule migrates to use `options`. New "Customer disambiguation" rule uses `options`. Yes/no confirmations stay as plain `"Confirm? (yes/no)"` text without options. |
| F | UI persistence | Deferred. Options stays in the dispatch child chat's `content_raw` until a UI client requests it. |

### 4.2 Schema change

In `app/domains/assistant/services/assistant/dispatch_agent.rb`:

```ruby
schema do
  string :status, description: "status: pending, confirmation, auto, done"
  string :prompt, description: "LLM Prompt for ActorAgent"
  string :confirmation_message, description: "User-facing message shown to staff"
  array  :tool_names, of: :string, description: "Tool names ActorAgent should be allowed to call"
  array  :options, description: "Optional choice menu — array of {label, value} objects when staff must pick from discrete options" do
    object do
      string :label, description: "Human-readable option text shown to staff"
      string :value, description: "Token staff types/picks to choose this option (e.g. '1', '2', 'yes', 'cancel')"
    end
  end
end
```

> **Fallback** if `ruby_llm-schema` does not support `array do object do ... end end`: use two parallel string arrays `option_labels` and `option_values`. Semantically identical, parser fuses them back into `{label, value}` pairs. Verify support by checking gem source under `~/.rvm/gems/` for `ruby_llm-schema` array element handling.

### 4.3 `ParsedDispatchResponse` change

Extend the Struct with an `:options` field:

```ruby
ParsedDispatchResponse = Struct.new(:status, :confirmation_message, :prompt, :tool_names, :options) do
  def self.empty
    @empty ||= new(nil, "", "", [].freeze, [].freeze).freeze
  end

  def self.from_content(content)
    # ... existing Hash/String/nil dispatch ...
    h = raw.with_indifferent_access
    new(
      h["status"].presence,
      h["confirmation_message"].to_s,
      h["prompt"].to_s,
      Array(h["tool_names"]).map(&:to_s),
      coerce_options(h["options"])
    )
  end

  def self.coerce_options(raw)
    Array(raw).filter_map do |o|
      next unless o.is_a?(Hash) || o.respond_to?(:with_indifferent_access)
      h = o.respond_to?(:with_indifferent_access) ? o.with_indifferent_access : o.to_h.with_indifferent_access
      label = h["label"].to_s
      value = h["value"].to_s
      next if label.empty? || value.empty?
      { label: label, value: value }
    end
  end
end
```

Malformed option entries (missing label or value, non-Hash, etc.) are silently dropped — the safety floor is "absent options" not "raise".

### 4.4 Prompt — new "## Confirmation message formatting" section

Inserted **after** the "## Output schema" section and **before** "## Choice options". Content:

```
## Confirmation message formatting

confirmation_message is shown to staff verbatim. When possible, format it
using GitHub-flavored markdown so UI clients render it richly; plain-text
channels (Messenger, console) will still show the source markdown as text,
which is generally readable.

Use markdown when it adds clarity:
  - **bold** for codes and entity names: **C-AAA1**, **Alice (P9N1Q)**, **SVC-HRCT**
  - numbered lists (`1.`, `2.`, `3.`) for choice menus instead of inline "(1) ... (2)"
  - `inline code` for tool names if you must mention one
  - tables for tabular data (the report rules already use this — see "## Reports")

Skip markdown when the message is a single short sentence ("Okay, cancelled.",
"Confirm? (yes/no)") — formatting that just wraps one phrase reads as noise.

Examples:

  Plain confirmation (no markdown needed):
    "Confirm? (yes/no)"

  Bold codes + numbered list for a busy-provider menu:
    "**Alice (P9N1Q)** is mid-session right now. Pick one:

     1. Queue for Alice anyway
     2. Queue for the next available provider
     3. Cancel"

  Bold codes in a write-confirmation narration:
    "Carl (**C-AAA1**) is coming in now — I'll get them queued for a Haircut
    (**SVC-HRCT**) with Carman (**P9N1Q**) and kick the session off straight
    away. Confirm? (yes/no)"
```

### 4.5 Prompt — new "## Choice options" section

Inserted **after** the "## Confirmation message formatting" section and **before** "## Tool catalog". Content:

```
## Choice options

When you need staff to pick from a discrete set of choices (busy-provider
fallback, ambiguous customer match, etc.), populate the `options` field with
an array of {label, value} objects. Use options ONLY with status "pending" or
"confirmation" — never with "auto" or "done".

Schema:
  "options": [
    {"label": "Queue for Carman (P9N1Q)",     "value": "1"},
    {"label": "Queue for next available",      "value": "2"},
    {"label": "Cancel",                        "value": "3"}
  ]

Rules:
  - ALWAYS include the numbered menu inline in confirmation_message too. The
    label text must match between options and the inline list. Plain-text
    channels (Messenger, console) render confirmation_message; UI clients
    may render options as buttons.
  - `value` is what staff will type. Use "1", "2", "3" for numbered menus.
    For yes/no-style menus, use the literal words ("yes", "no").
  - Options is OPTIONAL. A plain "Confirm? (yes/no)" turn for a write tool
    does NOT need options — the inline text is enough.
  - When staff replies with a value matching one of your options, treat the
    pick as their choice on the next turn. If they freeform reply ("actually
    try Sarah"), interpret that normally. Options is a suggestion, not a
    constraint.
```

### 4.6 Prompt — rewrite "Provider busy" rule

Current rule (lines 168–177) becomes:

```
6. Provider busy — if the provider is currently_busy, return status
   "confirmation" with the numbered menu in both confirmation_message AND
   the options field. Use markdown bold for the provider code and a
   numbered list for the menu:

     confirmation_message: short narration + inline numbered list, e.g.
       "**Alice (P9N1Q)** is mid-session right now. Pick one:

        1. Queue for Alice anyway
        2. Queue for the next available provider
        3. Cancel"

     options: [
       {"label": "Queue for Alice (P9N1Q)",     "value": "1"},
       {"label": "Queue for next available",     "value": "2"},
       {"label": "Cancel",                       "value": "3"}
     ]

     prompt: empty, tool_names: empty

   When staff replies "1" or "2", that pick IS implicit confirmation —
   go directly to status "auto" with tool_names = ["queue_customer"].
   DO NOT ask "Confirm? (yes/no)" again. "3" → status "pending" with
   a brief "Okay, cancelled." style message.
```

### 4.7 Prompt — new "## Customer disambiguation" section

Inserted after "## Code identification" and before "## Queue-only requests":

```
## Customer disambiguation

When find_customer returns more than one match for an ambiguous name
(e.g. "John" matches "John Smith" and "John Doe"), do NOT pick one —
ask staff to clarify with options. Use markdown for the inline menu
(bold the codes, numbered list for the picks):

  status: "pending"
  confirmation_message: "I found multiple matches for John. Which one?

                          1. John Smith — **C-AAA1**
                          2. John Doe — **C-BBB2**
                          3. None of these — add as a new walk-in"
  options: [
    {"label": "John Smith — C-AAA1",     "value": "1"},
    {"label": "John Doe — C-BBB2",       "value": "2"},
    {"label": "Add as new walk-in",      "value": "3"}
  ]
  prompt: empty, tool_names: empty

On the next turn, staff's pick (e.g. "1") tells you which customer code
to use. Proceed to the appropriate auto/confirmation status based on the
original action. If staff picks "Add as new walk-in", the flow becomes a
create_customer + queue/start chain.

A C-code in the original message (e.g. #C-AAA1) bypasses disambiguation —
it identifies the customer uniquely.
```

### 4.8 Prompt — new EXAMPLE 8 (busy provider with options)

Inserted at the end of the "## Examples" section:

```
EXAMPLE 8 — busy provider with structured options + markdown:
Input: "walk-in John with Alice for haircut"
Resolved: John → C-AAA1, Alice → P9N1Q (currently_busy), haircut → SVC-HRCT.
Output:
{
  "status": "confirmation",
  "confirmation_message": "**Alice (P9N1Q)** is mid-session right now. Pick one:\n\n1. Queue John for Alice anyway\n2. Queue John for the next available provider\n3. Cancel",
  "tool_names": [],
  "prompt": "",
  "options": [
    {"label": "Queue for Alice (P9N1Q)",     "value": "1"},
    {"label": "Queue for next available",     "value": "2"},
    {"label": "Cancel",                       "value": "3"}
  ]
}
```

### 4.9 Prompt — new EXAMPLE 9 (customer disambiguation)

Inserted after EXAMPLE 8:

```
EXAMPLE 9 — ambiguous customer match with markdown:
Input: "queue John"
find_customer("John") → [{code: "C-AAA1", name: "John Smith"}, {code: "C-BBB2", name: "John Doe"}]
Output:
{
  "status": "pending",
  "confirmation_message": "I found multiple matches for John. Which one?\n\n1. John Smith — **C-AAA1**\n2. John Doe — **C-BBB2**\n3. None of these — add as a new walk-in",
  "tool_names": [],
  "prompt": "",
  "options": [
    {"label": "John Smith — C-AAA1",     "value": "1"},
    {"label": "John Doe — C-BBB2",       "value": "2"},
    {"label": "Add as new walk-in",      "value": "3"}
  ]
}
```

## 5. Testing

### 5.1 Unit specs (`parsed_dispatch_response_spec.rb`)

Add to the existing `describe ".from_content"` block:

- parses an array of well-formed options
- drops malformed entries (missing label, missing value, non-Hash)
- empty options array stays empty
- coerces symbol-keyed option Hashes
- `.empty.options` is frozen (mutation raises FrozenError)

Total ~5 new examples.

### 5.2 E2E spec (`orchestrator_flows_spec.rb`)

The existing "Walk-in with busy provider end-to-end" scenario tests the busy-provider flow today via inline text matching. Extend it:

- Add an assertion that the dispatch child's last assistant message's `content_raw` contains the `options` array with the expected 3 entries.
- Assertion target: `dispatch_chat.assistant_messages.where(role: "assistant").last.content_raw["options"]`.
- Existing assertions on inline text (reply contains `(1)` and `(3)`) stay.

Add a new scenario "Customer disambiguation" exercising the new rule:

- Seed two customers: "John Smith" (C-AAA1) and "John Doe" (C-BBB2).
- Stub or rely on the real `find_customer` returning both matches.
- Call `Orchestrator.call(chat:, message: "queue John")`.
- Assert: dispatch returns status `pending`, options array has 3 entries (the two Johns + "add new walk-in"), confirmation_message contains both names + codes.
- Turn 2: `Orchestrator.call(chat:, message: "1")` should proceed with C-AAA1. Assert a Calendar::Event is queued for John Smith (not John Doe), and the dispatch chat is closed.

Cassette name: `features/assistant/v3_customer_disambiguation`.

### 5.3 Existing specs

The existing "Walk-in with busy provider end-to-end" cassette (currently `features/assistant/v3_walk_in_busy`) needs a rerecord because the dispatch prompt's busy-provider rule now requires `options` in the response AND the inline menu switches from `(1)` `(2)` `(3)` to markdown `1.` `2.` `3.`. Verify the actual cassette filename before rerecording.

The existing assertion in `orchestrator_flows_spec.rb` for that scenario uses `expect(reply_after_turn1).to include("(1)")` and `include("(3)")`. Update both to match the new markdown format — e.g. `match(/^\s*1\./m)` and `match(/^\s*3\./m)` — or assert against `dispatch_chat.last_assistant.content_raw["options"]` for a more semantic check. The latter is preferable because it tests the structured field directly, not just rendering.

Other scenarios are unaffected — their confirmation_message bodies do not include numbered menus and are not impacted by the markdown formatting guidance (which is "use when adds clarity", not mandatory).

## 6. Rollout

Single PR.

- Schema field is additive (existing clients ignoring `options` keep working).
- `ParsedDispatchResponse` change is backwards-compatible with existing constructor calls IF we set a default value — actually, adding a field to a `Struct.new` shifts positional args. Verify all `.new(...)` callsites (currently just `.empty`) and migrate to keyword construction OR pass `[]` for the new slot.

  Concretely: the existing constructor calls in `from_content`:
  ```ruby
  new(status, confirmation_message, prompt, tool_names)
  ```
  must become:
  ```ruby
  new(status, confirmation_message, prompt, tool_names, options)
  ```

- Rerecord 1 cassette (busy-provider), add 1 new cassette (disambiguation), update 1 spec, add unit tests.

## 7. Open questions (resolve during implementation)

- **`ruby_llm-schema` support for `array do object do ... end end`**: verify before implementing. If unsupported, use the parallel-string-arrays fallback documented in §4.2 and adjust `coerce_options` to fuse them.
- **`Assistant::Message#content_raw`** is JSONB and stores the dispatch's full structured output. Confirm the e2e assertion path `dispatch_chat.assistant_messages.where(role: "assistant").last.content_raw["options"]` works — `content_raw` should already be a Hash after the T8 fix.
- **Disambiguation edge case**: what if `find_customer` returns 5+ matches? The current draft limits the menu to "the matches + 'add new walk-in'". If the list grows, the menu becomes unwieldy. Cap at top 4 matches + "add new" for a 5-option max? Defer unless real usage shows it.

## 8. Out of scope

- Frontend UI rendering of options as buttons. The data is in `content_raw` of the dispatch child message; when the UI wants it, lift to a metadata column on `Assistant::Message` for direct broadcast.
- Orchestrator-side pick resolution / short-circuit execution. Picks still go through DispatchAgent on the next turn (existing pattern).
- Migrating yes/no confirmations to use options. The plain `"Confirm? (yes/no)"` flow is fine without structured options.
- Renderer abstraction. The LLM writes the inline text directly; no server-side composition layer.
