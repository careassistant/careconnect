# Chat Autocomplete System

## 1. Overview

The autocomplete system is an inline command completion layer for the Chat input box. It sits between the user's keystrokes and the Lexical editor, intercepting partially typed text and offering completions drawn from two sources:

- **Simple suggestions** — a static list of natural-language commands (e.g., "show customers", "waiting customers")
- **Template suggestions** — dynamic, multi-slot command patterns assembled at runtime from data broadcast over ActionCable (catalog services and today's booked customers)

The system is purely display-side: it does not submit anything, modify any state outside the editor, or communicate with the backend. Its job is to reduce keystrokes and eliminate typos on commands the AI assistant understands.

**How it fits into Chat.** The `<Chat>` root component owns the ActionCable subscription and the command template state. On every `subscribed` event, the backend enqueues `SendAvailableServicesJob` (which broadcasts `catalog_services`) and `SendCustomersTodayJob` (which broadcasts `customers`). The frontend receives those payloads in the `received` handler and calls `setServices` / `setCustomers` from `useCommandTemplates`, which rebuilds the template list. That list flows down as `commandTemplates` to `<ChatBox>`, which passes it into `<AutocompletePlugin>`.

```
Chat (owns subscription + template state)
  └── AutocompleteProvider (React context for dynamic suggestions)
        └── ChatBox (Lexical composer root)
              └── AutocompletePlugin (reads editor, renders ghost text)
                    └── useTemplateMatches (matching engine)
                          └── useCommandTemplates (template definitions)
```

---

## 2. Architecture

Four files, each with a single responsibility.

### `app/frontend/features/Chat/AutocompleteContext.jsx`

A React context that exposes a shared `suggestions` array and its setter to any component inside the `<AutocompleteProvider>` tree. This is the extension point for other parts of the app to inject simple `{ label, value }` suggestions at runtime without touching the plugin directly.

Currently `AutocompletePlugin` reads `contextSuggestions` from this context and merges them with the module-level `SIMPLE_SUGGESTIONS` constant before passing the combined list to `useTemplateMatches`. Nothing other than the plugin reads from this context today, but any child of `<AutocompleteProvider>` can call `useAutocompleteSuggestions()` and call `setSuggestions()` to push entries in.

### `app/frontend/features/Chat/Box/useCommandTemplates.js`

A hook that owns the **template state** — the list of structured command templates and the service/customer data they depend on.

It exposes `{ commandTemplates, services, setServices, customers, setCustomers }`. The `commandTemplates` array is memoized on `services` and `customers`: it only recomputes when those change. The hook is called in `<Chat>` (the root), not inside the `<ChatBox>`, because it needs to be co-located with the ActionCable `received` handler.

The `filterCustomersByBookings` internal function constructs slot options for the `customer` slot from the Immutable List of customers: for each customer it joins their `.name` and the booking's `Queue ID` into a single string. This means customer options are in the form `"John Smith QB-001"` — the full booking reference, not just the name.

### `app/frontend/features/Chat/Box/useTemplateMatches.js`

The matching engine. Given the current raw text, a flat list of simple suggestions, and the structured templates, it returns the list of `{ label, value }` suggestions to show. This is a pure `useMemo` with no side effects.

When input is empty it returns everything (all simples + all templates rendered as their full display form). When input is non-empty it runs prefix matching on simples and the recursive `matchTemplateAt` on templates.

### `app/frontend/features/Chat/Box/AutocompletePlugin.jsx`

A Lexical plugin that:

1. Registers a `registerUpdateListener` to mirror the editor's text content into local `rawText` state.
2. Calls `useTemplateMatches` to compute the current match list.
3. Registers five Lexical keyboard commands (`Tab`, `ArrowDown`, `ArrowUp`, `Enter`, `ArrowRight`) to navigate and confirm suggestions.
4. Renders the ghost-text overlay as a positioned `<div>` that visually overlaps the Lexical `ContentEditable`. The user sees their typed characters (rendered by Lexical) and the gray continuation (rendered by the plugin's overlay).

The plugin returns `null` when no suggestion is active, which means it has zero DOM footprint when idle.

---

## 3. Data Model

### Segment types

Templates are arrays of segments. There are exactly two segment types.

```js
{ type: "literal", text: "start " }
// A fixed string. The user must type this exactly (case-insensitive).
// The space is part of the text.

{ type: "slot", name: "service", options: ["haircut", "hair color", "massage"] }
// A variable placeholder. The user types one of the options.
// `name` is for display only (shown as [service] in ghost text when no option is selected).
// `options` is the exhaustive list of valid values.
```

### Suggestion shape

Both simple and template suggestions resolve to this shape before reaching the plugin:

```js
{ label: string, value: string }
// label — the full string shown in the autocomplete ghost overlay
// value — the string inserted into the editor when the user accepts
// label and value may differ: label shows the entire remaining template
// structure, value only advances through the next separator
```

### Template shape

```js
{
  segments: [
    { type: "literal", text: "start " },
    { type: "slot",    name: "service",  options: ["haircut", "hair color", "massage"] },
    { type: "literal", text: " session " },
    { type: "slot",    name: "customer", options: ["John Smith QB-001", "Jane Doe QB-002"] },
  ]
}
```

### The `ghost` / `insertExtra` contract

`matchTemplateAt` returns `{ ghost, insertExtra }` objects, not `{ label, value }`. The conversion happens in `useTemplateMatches`:

```js
label = rawText + r.ghost        // what the user sees (the overlay text)
value = rawText + r.insertExtra  // what gets inserted (may be shorter)
```

**Why they differ.** Consider the user typing `"start "` with the template above. The matching engine returns three suggestions, one per service option. For the `"haircut"` option:

```
ghost       = "haircut session [customer]"   // full preview of remaining template
insertExtra = "haircut session "             // just enough to advance past this slot + next literal
```

When the user accepts, the editor becomes `"start haircut session "` — the cursor is positioned ready for the customer slot. If `value` inserted the full `label`, the user would have `"start haircut session [customer]"` in their editor with a literal `[customer]` string, which is not what they want.

---

## 4. How `matchTemplateAt` Works

`matchTemplateAt(input, segments, segIdx, inputPos)` is called recursively. `input` is the full lowercased user input. `segIdx` is the index of the segment being evaluated. `inputPos` is how far into `input` has been consumed so far.

**Base case** (line 32): if `segIdx >= segments.length`, all segments have been matched. The match is valid only if `inputPos >= input.length` (nothing left over). If there's unmatched input after the last segment, the template doesn't match and `null` is returned.

### Literal segment — three cases

**Case 1: Partial literal** (lines 48-53). `remaining.length < literal.length` — the user hasn't finished typing this literal yet. If what they've typed is a valid prefix of the literal, return a single suggestion that completes the literal. `insertExtra` is only the rest of this literal (not the full remaining template) so accepting positions the cursor at the boundary between this literal and the next slot, ready for the user to continue typing.

**Case 2: No match** (line 61). `remaining` does not start with the full literal. Dead end — return `null`.

**Case 3: Full literal consumed** (lines 62-67). `remaining` starts with the full literal. Recurse into the next segment, advancing `inputPos` by `literal.length`.

### Slot segment — three cases

**Case 1: Full option consumed** (lines 76-87). One of the slot's options exactly prefixes the remaining input. Recurse past this slot to check whether subsequent input also fits the next segments. This is how the engine handles `"start haircut session "` — it matches `"haircut"` fully, recurses into the literal `" session "`, matches that, and then enters the customer slot.

**Case 2: Exact match with nothing left** (lines 98-112). The user's remaining input exactly equals a slot option (no partial completion left to show). If the next segment is a literal, ghost in that separator so the user knows what separator to type next. `insertExtra` is just the separator, positioning the cursor ready for the following slot.

**Case 3: Multiple partial matches** (lines 115-130). Multiple options start with the remaining input. One `{ ghost, insertExtra }` object is returned per matching option. `ghost` shows the completion characters plus the full remaining template structure. `insertExtra` shows only the completion characters plus the immediately following literal separator (if any), stopping before the next slot.

---

## 5. Keyboard UX

All five commands are registered at `COMMAND_PRIORITY_HIGH`, which means the plugin intercepts these keys before Lexical's default behavior (e.g., Lexical normally uses Tab for focus navigation; the plugin suppresses that when autocomplete is active).

Commands are only registered when `matches.length > 0`. When there are no matches the commands are unregistered and keys behave normally.

| Key | Behaviour |
|-----|-----------|
| `Tab` | **Special**: if there is exactly one match, accept it immediately. If there are multiple matches, cycle to the next suggestion (wraps). This means Tab is both "accept" and "cycle" depending on how many options are left. |
| `ArrowDown` | Cycle to the next suggestion (wraps to index 0 after the last). |
| `ArrowUp` | Cycle to the previous suggestion (wraps to the last after index 0). |
| `Enter` | Accept the currently selected suggestion. Does nothing if `selectedIndex < 0`. |
| `ArrowRight` | Accept the currently selected suggestion. Does nothing if `selectedIndex < 0`. |

`Enter` and `ArrowRight` use `selectedIndexRef` (a ref kept in sync with `selectedIndex` state) rather than `selectedIndex` directly. This avoids a stale closure: the command handler is registered in a `useEffect` that depends on `[editor, matches, selectedIndex, selectSuggestion]`, but using a ref for `selectedIndex` inside the handler ensures the freshest value is always read regardless of closure capture timing.

**Selection reset** (line 64): whenever `rawText` or `matches` changes, `selectedIndex` resets to `0` if there are matches, or `-1` if there are none. This means typing a new character always returns focus to the first suggestion.

**`isActive` flag** (line 150): the plugin is considered active when `matches.length > 0 && selectedIndex >= 0`. This is propagated upward via `onActiveChange` (using `useLayoutEffect` to avoid a render cycle) so `<ChatBox>` can hide the cycling placeholder while autocomplete is showing.

---

## 6. How to Add a New Command Template

Command templates are defined in `useCommandTemplates.js`. Here is a worked example: adding a `"cancel booking [customer]"` command where the customer slot is populated from the same customers list.

**Step 1: Add the template to the `commandTemplates` array in `useCommandTemplates.js`.**

The `"cancel"` template should only appear when there are customers with bookings to cancel. Mirror the guard pattern used for the `"start"` template:

```js
...(customers.size > 0
  ? [
      {
        segments: [
          { type: "literal", text: "cancel booking " },
          {
            type: "slot",
            name: "customer",
            options: filterCustomersByBookings(customers, "Upcoming"),
          },
        ],
      },
    ]
  : []),
```

Place this inside the `useMemo` array, after the existing `"start"` block.

**Step 2: The slot options.**

`filterCustomersByBookings` returns strings of the form `"John Smith QB-001"` (customer name + booking Queue ID joined by a space). If your command needs a different format, write a new filter function following the same `customers.flatMap(...).toJS()` pattern.

**Step 3: Write tests.**

Add a test in `spec/frontend/features/Chat/Box/__tests__/useCommandTemplates.test.js` verifying:

- The template is present when `customers.size > 0`.
- The template is absent when `customers` is empty.
- The customer slot options reflect the correct bookings.

Add integration tests in `spec/frontend/features/Chat/Box/__tests__/index.test.jsx` verifying:

- Typing `"cancel b"` shows the ghost completion `"ooking [customer]"`.
- Typing `"cancel booking "` shows individual customer options.
- Confirming a customer inserts the correct value.

**Step 4: No backend changes needed for this template.** Customer data is already broadcast via `SendCustomersTodayJob`. If your template requires data not currently in the broadcast payload, you will need to extend that job's `customers_today` Jbuilder block and update `filterCustomersByBookings` or write a new filter.

---

## 7. Extension Points

### `AutocompleteContext` — injecting dynamic simple suggestions

Any component inside `<AutocompleteProvider>` can call `useAutocompleteSuggestions()` and use `setSuggestions` to push `{ label, value }` pairs into the autocomplete. These are merged with `SIMPLE_SUGGESTIONS` in the plugin before matching:

```js
// In any child component of <AutocompleteProvider>:
import { useAutocompleteSuggestions } from "../AutocompleteContext"

function MyWidget() {
  const { setSuggestions } = useAutocompleteSuggestions()

  useEffect(() => {
    setSuggestions([
      { label: "schedule follow-up", value: "schedule follow-up" },
    ])
    return () => setSuggestions([])  // clean up on unmount
  }, [setSuggestions])
}
```

Note that `setSuggestions` replaces the entire array. If multiple components need to inject independently, they must coordinate — the context holds a single array. The current usage in the app has only the plugin reading from this context; no component writes to it yet.

### `SIMPLE_SUGGESTIONS` constant — static suggestions

For commands that are always available regardless of backend data (e.g., `"show customers"`, `"waiting customers"`), add entries to the `SIMPLE_SUGGESTIONS` constant at the top of `AutocompletePlugin.jsx` (line 24). These are module-level and never change at runtime.

### Segment types — extending the matcher

`matchTemplateAt` handles `"literal"` and `"slot"`. If a future command requires a different matching strategy (e.g., a free-text slot with no predefined options, or a numeric slot), you would add a new `seg.type` branch in `matchTemplateAt`. The recursive structure is open to extension: add a new `if (seg.type === "freetext")` block, return the appropriate `{ ghost, insertExtra }` pairs, and the rest of the system (navigation, rendering, acceptance) requires no changes.

### Backend data — adding new broadcast keys

The `received` handler in `Chat/index.jsx` (lines 32-44) dispatches on the keys present in the incoming ActionCable payload. To feed new data into the autocomplete:

1. Add a new key to the payload in the relevant Rails job (following the `SendAvailableServicesJob` pattern with Jbuilder).
2. Add a new `if ('your_key' in data)` branch in the `received` handler.
3. Call the appropriate setter from `useCommandTemplates` (or add a new state field to that hook if the data type is new).

The plugin does not need to change — it consumes `commandTemplates`, which is the already-assembled output of `useCommandTemplates`.

---

## Appendix: File Locations

| File | Path |
|------|------|
| Context provider | `app/frontend/features/Chat/AutocompleteContext.jsx` |
| Template state hook | `app/frontend/features/Chat/Box/useCommandTemplates.js` |
| Matching engine | `app/frontend/features/Chat/Box/useTemplateMatches.js` |
| Plugin + renderer | `app/frontend/features/Chat/Box/AutocompletePlugin.jsx` |
| Chat root (wires it all) | `app/frontend/features/Chat/index.jsx` |
| ChatBox (Lexical host) | `app/frontend/features/Chat/Box/index.jsx` |
| Template unit tests | `app/frontend/features/Chat/Box/__tests__/useCommandTemplates.test.js` |
| Plugin integration tests | `app/frontend/features/Chat/Box/__tests__/index.test.jsx` |
| Chat integration tests | `app/frontend/features/Chat/__tests__/index.test.jsx` |
| Services broadcast job | `app/jobs/assistant/send_available_services_job.rb` |
| Customers broadcast job | `app/jobs/assistant/send_customers_today_job.rb` |
| ActionCable channel | `app/channels/assistant/chat_channel.rb` |
