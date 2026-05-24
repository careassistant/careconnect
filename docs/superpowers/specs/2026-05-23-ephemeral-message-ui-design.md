# Ephemeral Message UI Design

**Date:** 2026-05-23
**Status:** Approved

## Overview

Add a shimmering, transient bubble to the Chat UI that displays ephemeral AI messages (e.g. "Queuing the customer now...") and disappears automatically when the next real message arrives via ActionCable.

## Context

The ActionCable channel already routes ephemeral messages correctly. In `Conversation/index.jsx`, `addMessage` detects `content.status == 'ephemeral'` and stores the message in `ephemeralRef` instead of appending it to the query cache. When any non-ephemeral message arrives, `ephemeralRef` is cleared. The ref is never rendered — this spec closes that gap.

## Design

### EphemeralMessage component

New file: `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx`

Props:
- `message` — the ephemeral message object (same shape as other messages)

Renders a bubble with:
- Same shape as `AIMessage`: `rounded-2xl rounded-bl-sm`
- `bg-white/60 dark:bg-zinc-800/60` — semi-transparent background
- `ring-1 ring-dashed ring-zinc-300 dark:ring-zinc-600` — dashed border signals transience
- `animate-pulse` on the text content — Tailwind's built-in opacity pulse (2s loop) gives a ghost shimmer
- `italic text-sm text-zinc-500 dark:text-zinc-400` — muted, italicised text
- No `MessageTime` footer — ephemeral messages have no persistent timestamp

### State change in Conversation

`ephemeralRef` is a plain ref so it does not trigger re-renders. Replace it with `useState`:

```js
const [ephemeralMsg, setEphemeralMsg] = useState(null)
```

Update `addMessage` in `useImperativeHandle`:
- On ephemeral: call `setEphemeralMsg(msg)`
- On any real message: call `setEphemeralMsg(null)` before updating the query cache

`setEphemeralMsg` must be added to the `useImperativeHandle` dependency array.

### Rendering slot

In the existing bottom slot (`Conversation/index.jsx` line ~155):

```jsx
{ephemeralMsg && <EphemeralMessage message={ephemeralMsg} />}
{sending && <SendingMessage text={sending} />}
{thinking && <ThinkingIndicator />}
```

Ephemeral sits above `ThinkingIndicator` so when both are present (edge case during rapid streaming), the ephemeral bubble appears first.

## ASCII Mockup

```
  ┌ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─┐
  │ Queuing the customer now...                   │  ← animate-pulse on text
  └─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─┘
  ● ● ●   ← ThinkingIndicator (when thinking=true)
```

## Files Changed

| File | Change |
|------|--------|
| `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx` | New component |
| `app/frontend/features/Chat/Conversation/index.jsx` | `ephemeralRef` → `useState`, render slot |

## Out of Scope

- Animation on entry/exit (fade-in/out transitions) — YAGNI, can add later
- Ephemeral messages with structured data (`DataTable`) — current use case is text-only status strings
