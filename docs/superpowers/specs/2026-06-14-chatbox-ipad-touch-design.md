# ChatBox — Touch Device (iPad) UI Design

**Date:** 2026-06-14  
**Branch:** chat-box-ipad-friendly  
**Scope:** `app/frontend/features/Chat/Box/`

---

## Problem

The ChatBox relies entirely on keyboard interactions — Tab to cycle suggestions, arrow keys to navigate, ghost text inline with the cursor. None of these work on a soft keyboard. On iPad or any touch device, users have no way to use the command autocomplete system.

**Core principle:** on touch, *selecting* replaces *typing*. The suggestion cards let the user tap a full command into the box, leaving only the customer name (freeform slot) as the only thing they need to key in.

---

## Device Detection

**Hook:** `Box/useTouchDevice.js`

Uses `window.matchMedia("(pointer: coarse)")` — true for any device where the primary pointer is touch (iPad, iPhone, Android tablet). Listens for change events so attaching a Bluetooth mouse mid-session correctly flips the UI back to desktop mode. Returns `false` during SSR.

```js
const mq = window.matchMedia("(pointer: coarse)");
const [isTouch, setIsTouch] = useState(mq.matches);
useEffect(() => {
  const handler = (e) => setIsTouch(e.matches);
  mq.addEventListener("change", handler);
  return () => mq.removeEventListener("change", handler);
}, []);
```

---

## Architecture

### New files

| File | Purpose |
|------|---------|
| `Box/useTouchDevice.js` | `pointer: coarse` media query hook |
| `Box/SuggestionCards.jsx` | Tappable card grid, rendered above pill |
| `Box/suggestionUtils.js` | `selectSuggestion(editor, text)` utility + `SIMPLE_SUGGESTIONS` constant |

### Modified files

| File | Change |
|------|--------|
| `Box/index.jsx` | Detect touch; render `SuggestionCards` + `DisconnectedBanner` above `Pill`; thread `isTouch` into `Pill` |
| `Box/AutocompletePlugin.jsx` | Accept `isTouch` prop; suppress keyboard bindings and ghost text on touch |
| `Box/CyclingPlaceholder.jsx` | Accept `isTouch` prop; render static "Type a message..." only |
| `Box/HoldProgressBar.jsx` | Accept `isTouch` prop; use `h-[4px]` instead of `h-[2px]` |
| `Box/SendButton.jsx` | Accept `isTouch` prop; bump to `size-11` (44px) touch target |
| `Box/ClearButton.jsx` | Accept `isTouch` prop; bump to `size-11` (44px) touch target |

### Component tree (touch)

```
sticky bottom-0 wrapper
  LexicalComposer
    HoldStateProvider
      SuggestionCards              ← new, above pill
      DisconnectedBanner           ← new, only when !cableConnected
      Pill (isTouch=true)
        AutocompletePlugin         → renders null, no keyboard bindings
        PlainTextPlugin + ContentEditable
        HoldProgressBar            → 4px
        FocusPlugin
        SubmitPlugin
        ClearButton                → 44px
        SendButton                 → 44px
        CyclingPlaceholder         → static text only
```

---

## `suggestionUtils.js`

Exports two things moved out of `AutocompletePlugin`:

**`SIMPLE_SUGGESTIONS`** — the static command list (`list available professionals`, `show customers`, etc.). Previously defined inline in `AutocompletePlugin`; now shared between `AutocompletePlugin` and `SuggestionCards`.

**`selectSuggestion(editor, text)`** — clears the editor root and inserts `text` as a new paragraph node, then selects the end. Previously inlined in `AutocompletePlugin`.

```js
export function selectSuggestion(editor, text) {
  editor.update(() => {
    $getRoot().clear();
    const paragraph = $createParagraphNode();
    const textNode = $createTextNode(text);
    paragraph.append(textNode);
    $getRoot().append(paragraph);
    textNode.selectEnd();
  });
  editor.focus();
}
```

---

## `SuggestionCards` component

### Data flow

```
useCommandTemplates()                          → templates
useLexicalComposerContext()                    → editor
useCareApp()                                   → cableConnected
editor update listener                         → rawText
FOCUS_COMMAND / BLUR_COMMAND                   → isFocused
useHoldState()                                 → holdActive
useTemplateMatches(rawText, SIMPLE_SUGGESTIONS, templates) → matches
```

### Visibility rule

```
visible = isFocused && holdActive === "idle" && cableConnected
```

- Focused + empty input → shows all templates (palette mode). `useTemplateMatches` already returns all templates when `rawText` is empty — no extra logic needed.
- Focused + typing → shows filtered matches.
- Hold-to-send or hold-to-clear in progress → hidden.
- Editor blurred → hidden.
- Disconnected (`cableConnected = false`) → hidden; banner shown instead. Explicit gate because `editor.setEditable(false)` does not reliably fire `BLUR_COMMAND`.

### Focus tracking

Registers `FOCUS_COMMAND` and `BLUR_COMMAND` at `COMMAND_PRIORITY_LOW`. These are observer-only registrations — they return `false` so they do not consume the event or interfere with other handlers.

### Card grid layout

Two-row horizontal grid — cards fill top-to-bottom, then left-to-right. Scrolls horizontally.

```css
display: grid;
grid-template-rows: 1fr 1fr;
grid-auto-flow: column;
grid-auto-columns: minmax(180px, auto);
overflow-x: auto;
gap: 8px;
padding: 8px 16px;
scrollbar-width: none;
```

With 8 matches: 4 columns × 2 rows. With 3 matches: 2 columns (2+1).

### Card content — slot token highlighting

Each match `label` string contains `[slot-name]` substrings produced by `buildDisplaySuffix` in `useTemplateMatches`. Parse with `/(\[[^\]]+\])/g`, render bracketed parts as highlighted `<span>` elements.

```jsx
label.split(/(\[[^\]]+\])/).map((part, i) =>
  /^\[/.test(part)
    ? <span key={i} className="rounded bg-zinc-200 px-1 text-xs text-zinc-600 dark:bg-zinc-700 dark:text-zinc-400">{part}</span>
    : part
)
```

### On tap

Calls `selectSuggestion(editor, match.value)`. For freeform-slot commands (e.g. "queue new customer [customer name]"), `match.value` contains text up to — but not including — the freeform slot. The editor is pre-filled with the command prefix; the user types only the customer name.

### Card sizing

Each card: `min-h-[44px]`, full text visible, no truncation (`whitespace-normal`).

---

## `AutocompletePlugin` changes

Receives `isTouch` boolean prop.

**Keyboard command registrations** — all five `editor.registerCommand` calls (Tab, ↑, ↓, Enter, →) are gated: `if (isTouch || matches.length === 0) return;` inside the effect. The cleanup functions are only called when the effect body registered them.

**`onActiveChange` callback** — always called with `false` when `isTouch`, keeping `CyclingPlaceholder` visible at all times on touch.

**Render** — early-returns `null` when `isTouch`, suppressing ghost text.

Hooks still execute unconditionally (React rules). The `isTouch` flag gates side-effects and render output only.

---

## Smaller touch adaptations

### `CyclingPlaceholder`

When `isTouch`: renders a plain `<div>` with only "Type a message..." and no `setInterval`. The cycling messages ("Press [Tab] Key...", "[Up][Down] Key...") are keyboard-specific and omitted.

### `HoldProgressBar`

When `isTouch`: `h-[4px]` instead of `h-[2px]` for better visibility on high-density screens.

### `SendButton` + `ClearButton`

When `isTouch`: outer button element uses `size-11` (44px × 44px) to meet Apple HIG minimum touch target recommendation. Icon size unchanged.

---

## `DisconnectedBanner`

Inline component defined in `Box/index.jsx` (too small to warrant its own file). Rendered between `SuggestionCards` and `Pill` when `isTouch && !cableConnected`.

```jsx
function DisconnectedBanner() {
  return (
    <div className="mx-4 mb-1 flex items-center gap-2 rounded-lg bg-red-50 px-3 py-2 text-sm text-red-600 dark:bg-red-950 dark:text-red-400">
      <span aria-hidden="true">⚠</span>
      Connection lost — messages will resume when reconnected
    </div>
  );
}
```

The red shimmer border on the pill is unchanged — the banner is additive.

---

## States summary

| State | Suggestion row | Pill |
|-------|---------------|------|
| Idle (unfocused, empty) | Hidden | Static placeholder |
| Focused, empty | All commands (palette) | Static placeholder |
| Typing | Filtered matches | Text + clear button |
| Hold-to-send | Hidden | Progress bar |
| Disconnected | Hidden (banner shown instead) | Disabled, red border |

---

## What is NOT changing

- Hold-to-send and hold-to-clear gestures (already pointer-agnostic)
- `HoldProgressBar` animation and colours
- Pill shape and border animations
- `HoldStateContext` and `HoldStateProvider`
- `SubmitPlugin` and `FocusPlugin`
- `useCommandTemplates` and `useTemplateMatches` (no changes)
- Desktop behaviour (all existing keyboard UX unchanged)

---

## Testing plan

- `useTouchDevice.test.js` — `matchMedia` mock; verifies change event updates state
- `suggestionUtils.test.js` — `selectSuggestion` inserts text and focuses editor
- `SuggestionCards.test.jsx` — hidden when blurred; shows all when focused+empty; filters when typing; hidden during hold; tapping card calls selectSuggestion
- `AutocompletePlugin` existing tests unchanged; add: when `isTouch=true`, no keyboard commands registered, renders null
- `CyclingPlaceholder.test.jsx` — when `isTouch`, no cycling, static text only
