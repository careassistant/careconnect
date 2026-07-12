# ChatBox — Visual Refresh & Send-Gesture Rework Design

**Date:** 2026-07-12
**Branch:** chat-box-ui-improvements
**Scope:** `app/frontend/features/Chat/Box/`

---

## Problem

The ChatBox works but reads as visually unfinished: stacked multi-line commands render as plain text with no distinction between a line already "queued" and the one currently being typed, the disconnected-state banner only appears on touch devices (desktop users only get a border-color change), and the hold-to-send gesture applies a uniform 1s delay regardless of device — even though `Enter` already submits instantly with zero delay, so the gesture only meaningfully guards against one thing: an accidental tap on the Send button/suggestion card while scrolling a touch screen.

This is a **visual polish + interaction consistency** pass, not a rearchitecture. Nothing about the autocomplete matching engine, command templates, or the underlying multi-line-single-submit model changes.

---

## What's changing

### 1. Queued lines become chips

Today, when a user stacks multiple lines before sending (e.g. three commands typed across three lines, submitted as one multi-line string), all lines render identically as plain text inside the Lexical `ContentEditable` — no visual hierarchy between "already typed, waiting to send" and "actively being typed."

**New behavior:** every paragraph except the last renders as a removable chip — a small pill showing the line's text with an index number and an "✕" to remove that specific line. Only the last (still-being-typed) paragraph remains live, editable text.

```
┌──────────────────────────────────────────────────┐
│ ① start new customer jerry Haircut #SVC-1...  ✕  │
│ ② attendance: Alice Cruz #P9ZJM is late       ✕  │
│ show cu̲stomers̲ [1/2]                    ✕   ➤  │
└──────────────────────────────────────────────────┘
```

**Mechanism (corrected — verified against `@lexical/plain-text` source):** `PlainTextPlugin` only ever has **one paragraph**; multi-line text is a single paragraph containing `LineBreakNode`s (`<p>line1<br>line2<br>line3</p>`), not one paragraph per line — confirmed in `node_modules/@lexical/plain-text/LexicalPlainText.dev.js`, and already implied by `selectSuggestion()`'s manual use of `$createLineBreakNode()`. There is no per-line paragraph to hide with CSS or remove as a node.

Instead, "committed" lines move **out of the Lexical editor entirely, into plain React state** owned by `Pill` (in `Box/index.jsx`):

- `Pill` holds `const [committedLines, setCommittedLines] = useState([])`.
- A new plugin, `CommitLinePlugin`, intercepts `Shift+Enter` (previously: insert a raw line break) and instead reads the active line's text, appends it to `committedLines`, and resets the editor to a single empty paragraph. Plain `Enter` is untouched — `SubmitPlugin` still owns it.
- `QueuedChips` is a plain presentational component: it receives `lines` (the `committedLines` array) and `onRemove(index)`, and renders one chip per entry. Removing a chip is `setCommittedLines((prev) => prev.filter((_, i) => i !== index))` — no Lexical node surgery.
- The Lexical editor now only ever contains the **current** line. `SubmitPlugin` and `SendButton` build the final multi-line string as `committedLines` plus the active line's trimmed text (if non-empty), joined with `"\n"`, then reset both the editor and `committedLines`.
- `AutocompletePlugin.jsx` and `SuggestionCards.jsx` keep their existing `lastLine`/`precedingText` newline-splitting logic **unchanged** — it looks unnecessary now (the editor's own content never contains `"\n"` from typing), but it still guards a real edge case: **pasting** a multi-line block bypasses `Shift+Enter` entirely and can still land raw `LineBreakNode`s in the one active paragraph. Removing that logic would regress paste handling. Pasted multi-line text is explicitly **not** auto-split into chips (see "What is NOT changing").

### 2. Send gesture: instant on desktop, 500ms hold on touch (down from 1000ms)

**Current:** `SendButton` and the suggestion-card "hold an empty card to send" shortcut both require a 1000ms pointer hold, on every device — but `Enter` already sends instantly with no hold at all. This means the button and the keyboard disagree, and the friction the hold is meant to add doesn't actually apply to keyboard users.

**New:**
- **Desktop (`!isTouch`):** clicking Send fires immediately — matching `Enter`. No hold, no progress bar.
- **Touch (`isTouch`):** unchanged mechanism, shorter duration — hold for 500ms (down from 1000ms). 500ms also happens to match the native iOS/Android long-press threshold, so the gesture reads as a standard platform affordance rather than a custom timing.
- The same split applies to the suggestion-card direct-send shortcut (holding an empty, unslotted card to fire it without focusing the input) — it's the same "send" action, just triggered from a card instead of the button.

**Not changing:** Hold-to-**clear** stays exactly as it is today — 3000ms, on every device (it was never touch-gated to begin with, and lowering it wasn't part of this request). It's a more destructive action (wipes the whole composer) and deserves the longer, unchanged window.

### 3. Disconnected banner shows on all devices

**Current:** `DisconnectedBanner` only renders when `isTouch && !cableConnected` — desktop users on a dropped connection only see the pill's border shimmer to red, with no explanatory text.

**New:** the `isTouch &&` gate is removed; the banner renders on any device when `!cableConnected`. The shimmering red border stays as-is (additive, not replaced).

### 4. Suggestion cards: formalize "always visible"

The original design gated the suggestion-card row behind `isFocused && holdActive === "idle" && cableConnected`, but that logic is currently commented out in `SuggestionCards.jsx` — cards render unconditionally today. This redesign keeps that: cards are always visible, and the dead commented-out visibility check is deleted (it was a stale note describing a decision that's now final).

### 5. General visual tightening

The pill and card-strip surfaces keep their current token-driven look (`--cc-input-bg`, `--cc-suggestion-border`, glass-blur cards) but with tightened spacing and a clearer visual hierarchy now that chips carry most of the "structure" work — the plain-text stacking that previously needed contrast tricks (muted vs. active color) is replaced by the chip/active-line split itself. No new design tokens are introduced; existing `--cc-*` custom properties are reused throughout.

---

## Components

### New

| File | Purpose |
|------|---------|
| `Box/QueuedChips.jsx` | Presentational: renders one removable chip per committed line from `lines`/`onRemove` props. No Lexical coupling. |
| `Box/CommitLinePlugin.jsx` | Lexical plugin: intercepts `Shift+Enter`, moves the active line's text into `committedLines` (via `onCommitLine` prop) instead of inserting a raw line break |

### Modified

| File | Change |
|------|--------|
| `Box/index.jsx` | `Pill` owns `committedLines` state (`useState`); renders `<QueuedChips>` and `<CommitLinePlugin>`; threads `committedLines` + reset/remove callbacks into `SubmitPlugin`, `SendButton`, `ClearButton`, `SuggestionCards`; removes `isTouch &&` gate on `DisconnectedBanner`; threads `isTouch` into `SuggestionCards` |
| `Box/SubmitPlugin.jsx` | `handleSubmit` builds the final string from `committedLines` + trimmed active-line text (joined `"\n"`), submits, then clears both the editor and `committedLines` |
| `Box/SendButton.jsx` | Same submission-building change as `SubmitPlugin`; branches on `isTouch`: desktop gets a plain `onClick` firing immediately, touch keeps `useHoldGesture` at `duration: 500`; `disabled`/`hasText` now also true when `committedLines.length > 0` |
| `Box/ClearButton.jsx` | Hold-to-clear (`onComplete`, still 3000ms, unchanged duration/devices) now also resets `committedLines`; `hasText` guard (`if (!hasText && !isHolding) return null`) now also true when `committedLines.length > 0`, so the button stays visible when chips exist even if the active line is empty |
| `Box/SuggestionCards.jsx` | Receives `isTouch` + `committedLines` props; `SuggestionButton` gets the desktop-instant / touch-500ms split for the empty-card send shortcut, and its hold-enable condition is extended so the shortcut never fires while chips are queued (`committedLines.length > 0` added alongside the existing `isSlotted || rawText != ''` check) — prevents silently discarding queued lines; deletes the commented-out visibility gate |
| `Box/useEditorHasText.js` | No code change — still reports only the active line's text; callers now OR it with `committedLines.length > 0` |
| `Box/HoldProgressBar.jsx` | No code change — now only ever visualizes touch-submit and clear-hold (desktop submit no longer produces hold state) |

### Unchanged

- `Box/AutocompletePlugin.jsx`, `useTemplateMatches.js`, `useCommandTemplates.js` — matching engine, keyboard bindings, and the `lastLine`/`precedingText` newline-splitting logic (kept for paste safety, see above) untouched
- `Box/HoldStateContext.jsx` — same `idle | submit | clear` shape; touch-submit and clear still flow through it, desktop-submit simply never enters `"submit"` state
- `Box/FocusPlugin.jsx`, `Box/CyclingPlaceholder.jsx`, `Box/useTouchDevice.js` — untouched

---

## Data flow (chips)

```
Pill (Box/index.jsx)
  │
  ├─ useState: committedLines: string[]
  │
  ├─ CommitLinePlugin: Shift+Enter → read active line text → if non-empty,
  │                     onCommitLine(text) appends to committedLines,
  │                     then editor.update(() => root.clear() + append
  │                     empty paragraph). Plain Enter untouched (SubmitPlugin).
  │
  ├─ QueuedChips: renders committedLines.map(...) as chips; chip "✕" →
  │                setCommittedLines(prev => prev.filter((_, i) => i !== idx))
  │                — pure React state update, no Lexical involvement
  │
  ├─ SubmitPlugin / SendButton: on submit, build
  │                text = activeLine.trim()
  │                  ? [...committedLines, activeLine.trim()].join("\n")
  │                  : committedLines.join("\n")
  │                (no-op if both are empty), call onSubmit(text), then
  │                clear the editor AND setCommittedLines([])
  │
  └─ ClearButton: hold-to-clear (3000ms, unchanged) → root.clear() AND
                   setCommittedLines([])
```

The editor itself only ever holds the current line — no CSS hiding, no multi-paragraph traversal required.

---

## Error handling / edge cases

- **Shift+Enter on an empty active line:** no-op (nothing committed, no empty chip created); `CommitLinePlugin` still calls `preventDefault()` so no raw line break leaks through.
- **Pasting multi-line text:** explicitly out of scope for auto-chipping (see "What is NOT changing") — pasted newlines land as raw `LineBreakNode`s in the single active paragraph, same as today, and are not split into chips. The user can still manually commit lines afterward with `Shift+Enter`.
- **Backspace from an empty active line does not "pop" the last chip back into the editor** — chip removal is only via the chip's own "✕". This is a deliberate scope cut (see "What is NOT changing"), not an oversight.
- **Hold-to-clear and chips:** the existing 250ms-interval word-by-word deletion during the 3s hold continues to operate on the active line only (unchanged); `committedLines` are cleared in one shot only when the hold *completes* at 3000ms, alongside the editor. Releasing early cancels everything, chips untouched.
- **Send/Clear button enablement:** both now must treat `committedLines.length > 0` as "has content," even when the active line is empty (e.g., two lines queued as chips, user backspaced the third line to nothing) — otherwise Send would incorrectly disable with real content still queued.
- **Suggestion-card direct-send shortcut vs. queued chips:** the card-hold-to-send shortcut (holding an empty, unslotted card) must not fire while `committedLines.length > 0`, or it would silently discard the queued lines. The shortcut's existing enable condition gets `committedLines.length > 0` added alongside `isSlotted || rawText != ''`.
- **Disconnected mid-hold (touch):** no change from current behavior — `EditablePlugin` already disables editing when `cableConnected` is false, which also disables the hold gesture via its existing `disabled` prop chain.

---

## Testing plan

- `QueuedChips.test.jsx` — renders one chip per entry in `lines`; clicking a chip's "✕" calls `onRemove` with that entry's index; renders nothing for an empty array.
- `CommitLinePlugin.test.jsx` — `Shift+Enter` with active-line text calls `onCommitLine` with that text and resets the editor to empty; `Shift+Enter` on an empty active line does not call `onCommitLine`; plain `Enter` is not intercepted (falls through to `SubmitPlugin`).
- `index.test.jsx` — full flow: type line 1, `Shift+Enter`, type line 2, `Shift+Enter`, type line 3, submit → `onSubmit` receives all three lines joined with `"\n"`; after submit, both the editor and the chip row are empty; removing a chip via its "✕" excludes that line from the eventual submission.
- `SendButton.test.jsx` — `isTouch=false`: a plain click (no hold) calls `onSubmit` immediately. `isTouch=true`: requires ~500ms of held pointer-down (fake timers) before firing; releasing early does not submit. Button is enabled when `committedLines` is non-empty even if the active line is empty.
- `ClearButton.test.jsx` — hold-to-clear (unchanged 3000ms) now also empties `committedLines`; button stays visible (not `null`) when chips exist even with an empty active line; existing 3000ms/word-deletion assertions stay as regression coverage.
- `SuggestionCards.test.jsx` — desktop-instant/touch-500ms split for the empty-card send shortcut; shortcut does not fire while `committedLines` is non-empty.
- `DisconnectedBanner` (in `index.test.jsx`) — now expected to render on both touch and non-touch when `cableConnected` is false; existing touch-only assertion updated.

---

## What is NOT changing

- Hold-to-clear gesture and its 3000ms duration, on any device (only *what* it resets grows to include `committedLines`)
- Autocomplete ghost-text, keyboard bindings (Tab/arrows/Enter cycling), and the `1/2`-style match-count badge
- `useCommandTemplates` / `useTemplateMatches` matching engine, and the `lastLine`/`precedingText` newline-splitting logic in `AutocompletePlugin`/`SuggestionCards` (kept for paste safety)
- Suggestion cards being always-visible (formalized, not altered)
- Design tokens (`--cc-*` custom properties) — reused, none added or renamed
- Pasted multi-line text is not auto-split into chips (lands as raw line breaks in the active line, same as today)
- Backspace does not "pop" a chip back into the editor — chip removal is only via its own "✕"
