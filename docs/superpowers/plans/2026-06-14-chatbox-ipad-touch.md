# ChatBox — Touch Device (iPad) UI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a tappable suggestion card grid above the chat input pill for touch devices (iPad, iPhone, Android), replacing the keyboard-driven ghost text / Tab-cycle autocomplete with a visual command palette.

**Architecture:** A new `SuggestionCards` component sits above the pill inside the same `LexicalComposer`; it independently reads editor state and derives matches from the same `useCommandTemplates` + `useTemplateMatches` hooks. `AutocompletePlugin` gains an `isTouch` prop to suppress itself. Shared logic (`selectSuggestion`, `SIMPLE_SUGGESTIONS`) is extracted to `suggestionUtils.js`. A `useTouchDevice` hook drives all conditional rendering at the `ChatBox` level.

**Tech Stack:** React, Lexical (`FOCUS_COMMAND`, `BLUR_COMMAND`, `COMMAND_PRIORITY_LOW`), Tailwind CSS, `window.matchMedia`

**Spec:** `docs/superpowers/specs/2026-06-14-chatbox-ipad-touch-design.md`

---

## File Map

| Status | File | Change |
|--------|------|--------|
| Create | `Box/suggestionUtils.js` | `SIMPLE_SUGGESTIONS` constant + `selectSuggestion(editor, text)` utility |
| Create | `Box/useTouchDevice.js` | `pointer: coarse` media query hook |
| Create | `Box/SuggestionCards.jsx` | Tappable 2-row card grid, shown above pill on touch |
| Modify | `Box/AutocompletePlugin.jsx` | Import from `suggestionUtils`; add `isTouch` prop to suppress on touch |
| Modify | `Box/CyclingPlaceholder.jsx` | Add `isTouch` prop → static "Type a message..." only |
| Modify | `Box/HoldProgressBar.jsx` | Add `isTouch` prop → 4px height; also wire it into Pill (currently unused) |
| Modify | `Box/SendButton.jsx` | Add `isTouch` prop → `size-11` (44px) touch target |
| Modify | `Box/ClearButton.jsx` | Add `isTouch` prop → `size-11` (44px) touch target |
| Modify | `Box/index.jsx` | Detect touch; render `SuggestionCards` + `DisconnectedBanner` above Pill; thread `isTouch` |

---

## Task 1: Create `suggestionUtils.js`

Extract the two pieces of `AutocompletePlugin` that `SuggestionCards` also needs.

**Files:**
- Create: `app/frontend/features/Chat/Box/suggestionUtils.js`

- [ ] **Create the file**

```js
// app/frontend/features/Chat/Box/suggestionUtils.js
import {
  $createParagraphNode,
  $createTextNode,
  $getRoot,
} from "lexical";

export const SIMPLE_SUGGESTIONS = [
  { label: "list available professionals", value: "list available professionals" },
  { label: "show customers", value: "show customers" },
  { label: "waiting customers", value: "waiting customers" },
  { label: "in-session customers", value: "in-session customers" },
];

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

- [ ] **Update `AutocompletePlugin.jsx` to import from `suggestionUtils`**

At the top of `AutocompletePlugin.jsx`, replace the inline `SIMPLE_SUGGESTIONS` constant and the `selectSuggestion` callback with imports:

```jsx
// Add this import
import { SIMPLE_SUGGESTIONS, selectSuggestion } from "./suggestionUtils";
```

Remove the `SIMPLE_SUGGESTIONS` array that currently reads:
```js
const SIMPLE_SUGGESTIONS = [
  { label: "list available professionals", value: "list available professionals" },
  { label: "show customers", value: "show customers" },
  { label: "waiting customers", value: "waiting customers" },
  { label: "in-session customers", value: "in-session customers" },
];
```

Replace the `selectSuggestion` `useCallback` in `AutocompletePlugin`:
```js
// REMOVE this entire block:
const selectSuggestion = useCallback(
  (text) => {
    editor.update(() => {
      $getRoot().clear();
      const paragraph = $createParagraphNode();
      const textNode = $createTextNode(text);
      paragraph.append(textNode);
      $getRoot().append(paragraph);
      textNode.selectEnd();
    });
    editor.focus();
  },
  [editor],
);
```

And use the imported `selectSuggestion` directly — it no longer needs `useCallback` since it's a stable import. All call sites `selectSuggestion(matches[...].value)` become `selectSuggestion(editor, matches[...].value)`.

Remove unused imports from `AutocompletePlugin.jsx` if they are now only used by the deleted code:
- `$createParagraphNode`, `$createTextNode`, `$getRoot` from `lexical` (only remove if no longer used in that file)
- `useCallback` from `react` (only remove if no longer used)

- [ ] **Commit**

```bash
git add app/frontend/features/Chat/Box/suggestionUtils.js app/frontend/features/Chat/Box/AutocompletePlugin.jsx
git commit -m "refactor: extract SIMPLE_SUGGESTIONS and selectSuggestion to suggestionUtils"
```

---

## Task 2: Create `useTouchDevice.js`

- [ ] **Create the file**

```js
// app/frontend/features/Chat/Box/useTouchDevice.js
import { useEffect, useState } from "react";

export function useTouchDevice() {
  const [isTouch, setIsTouch] = useState(() => {
    if (typeof window === "undefined") return false;
    return window.matchMedia("(pointer: coarse)").matches;
  });

  useEffect(() => {
    const mq = window.matchMedia("(pointer: coarse)");
    const handler = (e) => setIsTouch(e.matches);
    mq.addEventListener("change", handler);
    return () => mq.removeEventListener("change", handler);
  }, []);

  return isTouch;
}
```

- [ ] **Commit**

```bash
git add app/frontend/features/Chat/Box/useTouchDevice.js
git commit -m "feat: add useTouchDevice hook (pointer: coarse media query)"
```

---

## Task 3: Update `AutocompletePlugin.jsx` — add `isTouch` prop

When `isTouch` is true: skip all keyboard command registrations, always report `onActiveChange(false)`, and render null.

**Files:**
- Modify: `app/frontend/features/Chat/Box/AutocompletePlugin.jsx`

- [ ] **Add `isTouch` to the function signature**

```jsx
export function AutocompletePlugin({ onActiveChange, isTouch }) {
```

- [ ] **Gate keyboard command registrations on `!isTouch`**

Find the `useEffect` that registers Tab, ↑, ↓, Enter, → commands (currently `useEffect(() => { if (matches.length === 0) return; ... }, [...])`). Add `isTouch` to the early-return guard:

```js
useEffect(() => {
  if (isTouch || matches.length === 0) return;
  // ... rest of the keyboard registrations unchanged ...
}, [isTouch, editor, matches, selectedIndex, selectSuggestion]);
```

Add `isTouch` to the dependency array.

- [ ] **Always report `false` via `onActiveChange` when `isTouch`**

Find the `useLayoutEffect` that calls `onActiveChangeRef.current?.(isActive)`. Update it:

```js
useLayoutEffect(() => {
  onActiveChangeRef.current?.(isTouch ? false : isActive);
}, [isActive, isTouch]);
```

- [ ] **Return null early when `isTouch`**

Find the final render check `if (!isActive || !matches[selectedIndex]) return null;`. Change it to:

```js
if (isTouch || !isActive || !matches[selectedIndex]) return null;
```

- [ ] **Commit**

```bash
git add app/frontend/features/Chat/Box/AutocompletePlugin.jsx
git commit -m "feat: add isTouch prop to AutocompletePlugin — suppresses keyboard bindings and ghost text on touch"
```

---

## Task 4: Update `CyclingPlaceholder.jsx`

On touch, skip the interval entirely and render only the static first message.

**Files:**
- Modify: `app/frontend/features/Chat/Box/CyclingPlaceholder.jsx`

- [ ] **Add `isTouch` prop and conditional logic**

Replace the entire file content with:

```jsx
import { useEffect, useRef, useState } from "react";

const MESSAGES = [
  "Type a message...",
  "Press [Tab] Key to see options",
  "[Up][Down] Key to cycle options",
];

const INTERVAL_MS = 30000;

export function CyclingPlaceholder({ placeholderRef, isTouch }) {
  const [index, setIndex] = useState(() =>
    Math.floor(Math.random() * MESSAGES.length),
  );
  const intervalRef = useRef(null);

  useEffect(() => {
    if (isTouch) return;
    intervalRef.current = setInterval(() => {
      setIndex((prev) => (prev + 1) % MESSAGES.length);
    }, INTERVAL_MS);
    return () => clearInterval(intervalRef.current);
  }, [isTouch]);

  return (
    <div
      ref={placeholderRef}
      className="pointer-events-none absolute top-[-1px] left-0 text-zinc-400 transition-opacity duration-300"
    >
      {isTouch ? "Type a message..." : MESSAGES[index]}
    </div>
  );
}
```

- [ ] **Commit**

```bash
git add app/frontend/features/Chat/Box/CyclingPlaceholder.jsx
git commit -m "feat: CyclingPlaceholder shows static placeholder on touch (no Tab/arrow hints)"
```

---

## Task 5: Update `HoldProgressBar.jsx` and wire it into `Pill`

`HoldProgressBar` exists but is not rendered anywhere in production. Add `isTouch` prop for 4px height, then wire it into `Pill`.

**Files:**
- Modify: `app/frontend/features/Chat/Box/HoldProgressBar.jsx`
- Modify: `app/frontend/features/Chat/Box/index.jsx` (wiring only — full index.jsx changes in Task 8)

- [ ] **Add `isTouch` prop to `HoldProgressBar`**

```jsx
import { useHoldState } from "./HoldStateContext";

const LABELS = { submit: "Sending", clear: "Clearing" };

export function HoldProgressBar({ isTouch }) {
  const { active, progress } = useHoldState();
  if (active === "idle") return null;

  const percent = Math.min(Math.max(Math.round(progress * 100), 0), 100);
  const color = active === "clear" ? "var(--cc-danger)" : "var(--cc-accent)";
  const height = isTouch ? "h-[4px]" : "h-[2px]";

  return (
    <div
      role="progressbar"
      data-action={active}
      aria-label={LABELS[active]}
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={percent}
      className={`pointer-events-none absolute top-0 left-0 ${height} rounded-t-2xl transition-[width] duration-75 ease-linear`}
      style={{ width: `${percent}%`, background: color }}
    />
  );
}
```

- [ ] **Commit**

```bash
git add app/frontend/features/Chat/Box/HoldProgressBar.jsx
git commit -m "feat: HoldProgressBar accepts isTouch prop (4px on touch, 2px on desktop)"
```

---

## Task 6: Update `SendButton.jsx` and `ClearButton.jsx` — 44px touch targets

**Files:**
- Modify: `app/frontend/features/Chat/Box/SendButton.jsx`
- Modify: `app/frontend/features/Chat/Box/ClearButton.jsx`

- [ ] **Add `isTouch` to `SendButton`**

Change the function signature:
```jsx
export function SendButton({ onSubmit = () => {}, isTouch }) {
```

Change the button's size class. Find:
```jsx
className={`flex size-7 shrink-0 items-center justify-center rounded-full transition ${isHolding ? "scale-95 opacity-80" : ""}`}
```

Replace with:
```jsx
className={`flex shrink-0 items-center justify-center rounded-full transition ${isTouch ? "size-11" : "size-7"} ${isHolding ? "scale-95 opacity-80" : ""}`}
```

- [ ] **Add `isTouch` to `ClearButton`**

Change the function signature:
```jsx
export function ClearButton({ isTouch }) {
```

Find the button className:
```jsx
className={`flex size-8 items-center justify-center rounded-lg transition ${isHolding ? "scale-95 opacity-80" : ""}`}
```

Replace with:
```jsx
className={`flex items-center justify-center rounded-lg transition ${isTouch ? "size-11" : "size-8"} ${isHolding ? "scale-95 opacity-80" : ""}`}
```

- [ ] **Commit**

```bash
git add app/frontend/features/Chat/Box/SendButton.jsx app/frontend/features/Chat/Box/ClearButton.jsx
git commit -m "feat: SendButton and ClearButton use 44px touch targets on touch devices"
```

---

## Task 7: Create `SuggestionCards.jsx`

The new card grid component. It independently reads editor state and derives matches — no shared context needed.

**Files:**
- Create: `app/frontend/features/Chat/Box/SuggestionCards.jsx`

- [ ] **Create the file**

```jsx
// app/frontend/features/Chat/Box/SuggestionCards.jsx
import { useEffect, useState } from "react";
import {
  $getRoot,
  BLUR_COMMAND,
  COMMAND_PRIORITY_LOW,
  FOCUS_COMMAND,
} from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { useCommandTemplates } from "./useCommandTemplates";
import { useTemplateMatches } from "./useTemplateMatches";
import { SIMPLE_SUGGESTIONS, selectSuggestion } from "./suggestionUtils";
import { useHoldState } from "./HoldStateContext";

function highlightSlots(label) {
  return label.split(/(\[[^\]]+\])/).map((part, i) =>
    /^\[/.test(part) ? (
      <span
        key={i}
        className="rounded bg-zinc-200 px-1 text-xs text-zinc-600 dark:bg-zinc-700 dark:text-zinc-400"
      >
        {part}
      </span>
    ) : (
      part
    ),
  );
}

export function SuggestionCards() {
  const [editor] = useLexicalComposerContext();
  const { cableConnected } = useCareApp();
  const { active: holdActive } = useHoldState();
  const [isFocused, setIsFocused] = useState(false);
  const [rawText, setRawText] = useState("");

  const { commandTemplates } = useCommandTemplates();
  const matches = useTemplateMatches(rawText, SIMPLE_SUGGESTIONS, commandTemplates);

  useEffect(() => {
    return editor.registerUpdateListener(({ editorState }) => {
      editorState.read(() => {
        setRawText($getRoot().getTextContent());
      });
    });
  }, [editor]);

  useEffect(() => {
    const unregisterFocus = editor.registerCommand(
      FOCUS_COMMAND,
      () => { setIsFocused(true); return false; },
      COMMAND_PRIORITY_LOW,
    );
    const unregisterBlur = editor.registerCommand(
      BLUR_COMMAND,
      () => { setIsFocused(false); return false; },
      COMMAND_PRIORITY_LOW,
    );
    return () => {
      unregisterFocus();
      unregisterBlur();
    };
  }, [editor]);

  const visible = isFocused && holdActive === "idle" && cableConnected;
  if (!visible || matches.length === 0) return null;

  return (
    <div
      className="grid grid-rows-2 grid-flow-col gap-2 overflow-x-auto px-4 pb-2 [scrollbar-width:none]"
      style={{ gridAutoColumns: "minmax(180px, auto)" }}
    >
      {matches.map((match, i) => (
        <button
          key={i}
          type="button"
          onPointerDown={(e) => {
            e.preventDefault();
            selectSuggestion(editor, match.value);
          }}
          className="min-h-[44px] rounded-xl bg-zinc-100 px-3 py-2 text-left text-sm text-zinc-700 dark:bg-zinc-800 dark:text-zinc-300"
        >
          {highlightSlots(match.label)}
        </button>
      ))}
    </div>
  );
}
```

**Why `onPointerDown` + `e.preventDefault()`:** Prevents the editor from losing focus (which would fire `BLUR_COMMAND` and hide the cards) before `selectSuggestion` runs. The editor stays focused and the card selection takes effect immediately.

- [ ] **Commit**

```bash
git add app/frontend/features/Chat/Box/SuggestionCards.jsx
git commit -m "feat: add SuggestionCards component — tappable command card grid for touch devices"
```

---

## Task 8: Update `Box/index.jsx` — wire everything together

This is the final task. It wires `useTouchDevice`, renders `SuggestionCards` + `DisconnectedBanner` above the pill, threads `isTouch` into all child components, and adds `HoldProgressBar` to the `Pill` render (it's been missing from the component tree).

**Files:**
- Modify: `app/frontend/features/Chat/Box/index.jsx`

- [ ] **Replace the entire file with the updated version**

```jsx
import { useCallback, useEffect, useRef } from "react";
import { LexicalComposer } from "@lexical/react/LexicalComposer";
import { PlainTextPlugin } from "@lexical/react/LexicalPlainTextPlugin";
import { ContentEditable } from "@lexical/react/LexicalContentEditable";
import { HistoryPlugin } from "@lexical/react/LexicalHistoryPlugin";
import { LexicalErrorBoundary } from "@lexical/react/LexicalErrorBoundary";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { SubmitPlugin } from "./SubmitPlugin";
import { FocusPlugin } from "./FocusPlugin";
import { SendButton } from "./SendButton";
import { ClearButton } from "./ClearButton";
import { HoldStateProvider, useHoldState } from "./HoldStateContext";
import { AutocompletePlugin } from "./AutocompletePlugin";
import { CyclingPlaceholder } from "./CyclingPlaceholder";
import { HoldProgressBar } from "./HoldProgressBar";
import { SuggestionCards } from "./SuggestionCards";
import { useTouchDevice } from "./useTouchDevice";
import { useCareApp } from "@/features/Chat/CareAppContext";

function EditablePlugin({ enabled }) {
  const [editor] = useLexicalComposerContext();
  useEffect(() => {
    editor.setEditable(enabled);
  }, [editor, enabled]);
  return null;
}

function DisconnectedBanner() {
  return (
    <div className="mx-4 mb-1 flex items-center gap-2 rounded-lg bg-red-50 px-3 py-2 text-sm text-red-600 dark:bg-red-950 dark:text-red-400">
      <span aria-hidden="true">⚠</span>
      Connection lost — messages will resume when reconnected
    </div>
  );
}

const initialConfig = {
  namespace: "ChatBox",
  onError: (error) => {
    throw error;
  },
};

function Pill({ focusRef, placeholderRef, onSubmit, minHeight, isTouch }) {
  const { active } = useHoldState();
  const { cableConnected } = useCareApp();

  const pillClass =
    !cableConnected ? "animate-spin-border-red-shimmering"
    : active === "submit" ? "animate-spin-border-success"
    : active === "clear" ? "animate-spin-border-red"
    : "cc-input-pill";

  return (
    <div
      className={`relative flex items-end gap-2 rounded-2xl px-4 py-2 ${pillClass}`}
      onClick={() => focusRef.current?.()}
    >
      <HoldProgressBar isTouch={isTouch} />
      <div
        className="relative flex-1 overflow-y-auto text-sm"
        style={{
          color: "var(--cc-input-text)",
          maxHeight: "240px",
          minHeight,
        }}
      >
        <AutocompletePlugin
          isTouch={isTouch}
          onActiveChange={(active) => {
            if (placeholderRef.current)
              placeholderRef.current.style.display = active ? "none" : "";
          }}
        />
        <PlainTextPlugin
          contentEditable={
            <ContentEditable
              className="outline-none [&>p]:m-0"
              aria-placeholder="Type a message..."
              placeholder={
                <CyclingPlaceholder
                  placeholderRef={placeholderRef}
                  isTouch={isTouch}
                />
              }
            />
          }
          ErrorBoundary={LexicalErrorBoundary}
        />
      </div>
      <HistoryPlugin />
      <FocusPlugin focusRef={focusRef} />
      <SubmitPlugin onSubmit={onSubmit} />
      <EditablePlugin enabled={cableConnected} />
      <ClearButton isTouch={isTouch} />
      <SendButton onSubmit={onSubmit} isTouch={isTouch} />
    </div>
  );
}

export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null);
  const placeholderRef = useRef(null);
  const isTouch = useTouchDevice();
  const { cableConnected } = useCareApp();

  const handleSubmit = useCallback(
    (text) => {
      onSubmit(text);
    },
    [onSubmit],
  );

  return (
    <div
      className={`sticky bottom-0 px-4 pb-3 ${className}`}
      style={{ background: "var(--cc-app-bg)" }}
    >
      <LexicalComposer initialConfig={initialConfig}>
        <HoldStateProvider>
          {isTouch && <SuggestionCards />}
          {isTouch && !cableConnected && <DisconnectedBanner />}
          <Pill
            focusRef={focusRef}
            placeholderRef={placeholderRef}
            onSubmit={handleSubmit}
            minHeight={minHeight}
            isTouch={isTouch}
          />
        </HoldStateProvider>
      </LexicalComposer>
    </div>
  );
}
```

- [ ] **Commit**

```bash
git add app/frontend/features/Chat/Box/index.jsx
git commit -m "feat: wire touch UI into ChatBox — SuggestionCards, DisconnectedBanner, HoldProgressBar, isTouch threading"
```

---

## Verification checklist (manual, on a touch device or DevTools touch simulation)

- [ ] Open DevTools → toggle device emulation to an iPad (pointer: coarse)
- [ ] Tap the pill → suggestion card grid appears showing all commands
- [ ] Type "start" → cards filter to only "start ..." commands
- [ ] Tap a card with a freeform slot (e.g. "start [new customer] ...") → editor pre-fills with "start ", keyboard opens, cursor ready
- [ ] Tap a complete card (e.g. "show customers") → editor fills entirely, card grid updates
- [ ] Hold send button → progress bar appears at 4px height, border animates
- [ ] Hold clear button → progress bar appears red
- [ ] Cards disappear during hold gesture, reappear after release
- [ ] Disconnect cable (simulate via DevTools network) → red banner appears above pill, card grid disappears
- [ ] On desktop (pointer: fine) → ghost text and Tab/arrow keys work as before, no cards shown
