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

**Mechanism:** the Lexical document model doesn't change — it's still one editor with N paragraphs, still submitted as one multi-line string via `$getRoot().getTextContent()` on send. Only the *visual* representation changes:

- A new `QueuedChips` component reads the same `rawText` (via its own `editor.registerUpdateListener`, following the existing per-component pattern already used in `AutocompletePlugin` and `SuggestionCards` — no shared state lift needed) and renders one chip per line except the last.
- The real `ContentEditable` hides every paragraph but the last via CSS (extending the existing `[&>p]:m-0` arbitrary-variant className to add `[&>p:not(:last-child)]:hidden`). Lexical still tracks all paragraphs internally — cursor movement, newlines, and text content are unaffected. Only their rendered box is hidden, and `QueuedChips` provides the visible stand-in.
- Clicking a chip's "✕" removes that specific paragraph node from the editor (`$getRoot().getChildren()[i].remove()`) inside an `editor.update()` call, then restores selection to the end of the (now shorter) document — mirroring the `selectEnd()` pattern already used in `ClearButton`.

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
| `Box/QueuedChips.jsx` | Renders one removable chip per committed (non-active) line; owns the "remove this line" interaction |

### Modified

| File | Change |
|------|--------|
| `Box/index.jsx` | Render `<QueuedChips />` inside `Pill`; extend `ContentEditable` className to hide non-last paragraphs; remove `isTouch &&` gate on `DisconnectedBanner`; thread `isTouch` into `SuggestionCards` |
| `Box/SendButton.jsx` | Branch on `isTouch`: desktop gets a plain `onClick` that fires the existing submit logic immediately; touch keeps `useHoldGesture` but at `duration: 500` |
| `Box/SuggestionCards.jsx` | `SuggestionButton` gets the same desktop-instant / touch-500ms split for the empty-card send shortcut; accepts `isTouch` prop from parent; delete the commented-out visibility gate |
| `Box/HoldProgressBar.jsx` | No code change — now only ever visualizes touch-submit and clear-hold (desktop submit no longer produces hold state) |

### Unchanged

- `Box/ClearButton.jsx` and its 3000ms hold, on all devices
- `Box/AutocompletePlugin.jsx`, `useTemplateMatches.js`, `useCommandTemplates.js` — matching engine and keyboard bindings untouched
- `Box/HoldStateContext.jsx` — same `idle | submit | clear` shape; touch-submit and clear still flow through it, desktop-submit simply never enters `"submit"` state
- `Box/SubmitPlugin.jsx` — Enter-to-submit behavior unchanged
- `Box/FocusPlugin.jsx`, `Box/CyclingPlaceholder.jsx`, `Box/useTouchDevice.js` — untouched

---

## Data flow (chips)

```
editor (Lexical, N paragraphs)
  │
  ├─ registerUpdateListener → rawText (existing pattern, independently
  │                            subscribed in AutocompletePlugin,
  │                            SuggestionCards, and now QueuedChips)
  │
  ├─ QueuedChips: rawText.split("\n").slice(0, -1) → one chip per line
  │                 chip "✕" → editor.update(() => remove paragraph i,
  │                             selectEnd())
  │
  └─ ContentEditable: renders all paragraphs (Lexical's normal behavior),
                       CSS hides all but the last — the visible text a
                       user sees while typing is only the active line
```

Submission is unaffected: `SendButton` / `SubmitPlugin` still call `$getRoot().getTextContent()` and submit the full multi-line string, chips included.

---

## Error handling / edge cases

- **Removing a line moves the cursor:** after a chip's paragraph is removed, selection is restored to the end of the document (`$getRoot().selectEnd()`) so typing resumes naturally in the (new) last line — same pattern `ClearButton` already uses after its word-deletion interval.
- **Removing down to zero lines:** can't happen — chips only render for lines *before* the last, so the last (live) line always remains; the minimum document state is a single empty paragraph, same as today.
- **Disconnected mid-hold (touch):** no change from current behavior — `EditablePlugin` already disables editing when `cableConnected` is false, which also disables the hold gesture via its existing `disabled` prop chain.

---

## Testing plan

- `QueuedChips.test.jsx` — renders exactly N-1 chips for N lines; clicking a chip's "✕" removes that specific line's text from the editor while leaving other lines and the active line intact; removing the only non-last line drops back to zero chips.
- `index.test.jsx` — non-last paragraphs are hidden from the rendered `ContentEditable` (not visible to the user) but still included in the text Lexical reports on submit (full multi-line string reaches `onSubmit`).
- `SendButton.test.jsx` — `isTouch=false`: a plain click (no hold) calls `onSubmit` immediately. `isTouch=true`: requires ~500ms of held pointer-down (fake timers) before firing; releasing early does not submit.
- `SuggestionCards.test.jsx` — same instant-vs-500ms-hold split, applied to the empty/unslotted card send shortcut.
- `DisconnectedBanner` (in `index.test.jsx`) — now expected to render on both touch and non-touch when `cableConnected` is false; existing touch-only assertion updated.
- `ClearButton.test.jsx` — no behavior change expected; existing 3000ms assertions stay as regression coverage.

---

## What is NOT changing

- Multi-line-stacked-into-one-submission model (chips are a visual layer on top of the exact same Lexical document)
- Hold-to-clear gesture and its 3000ms duration, on any device
- Autocomplete ghost-text, keyboard bindings (Tab/arrows/Enter cycling), and the `1/2`-style match-count badge
- `useCommandTemplates` / `useTemplateMatches` matching engine
- Suggestion cards being always-visible (formalized, not altered)
- Design tokens (`--cc-*` custom properties) — reused, none added or renamed
