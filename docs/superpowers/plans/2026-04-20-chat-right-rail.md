# Chat Right-Rail Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the ChatBox toolbar with a permanent right icon rail whose buttons navigate to routed panels in the existing aside, add a 1-second press-and-hold confirmation to the Send and Clear buttons, and introduce a scoped CSS-variable theme token system covering the new components and the ChatBox surface.

**Architecture:** Tokens first (CSS variables in `app/frontend/styles/theme.css` imported once, `:root` + `.dark` variants, values replicate today's palette). Shared primitives next (`useEditorHasText`, `useHoldGesture`, `HoldStateContext`, `HoldProgressBar`). Then button refactors (inline `ClearButton`, hold-gesture `SendButton`), ChatBox surface refactor, shared `PanelShell`, list-body extractions into panel folders, `RightRail` + `RailIcon` components, route wiring in `App.tsx`, layout changes in `ChatPage.tsx`, and finally deletion of the old Toolbar + dropups. Tests are written first per TDD.

**Tech Stack:** React 19 + react-router-dom v7, Lexical editor, Tailwind v4 (CSS-variable friendly), Immutable.js `List`, Jest + React Testing Library (with `@testing-library/user-event`), heroicons. Existing project patterns: `__tests__/` co-located, mock `lexical`/`@lexical/react/*` via `jest/__mocks__/`, context provider `CareAppContext` seeded via `ContextSeeder` pattern in tests.

**One clarification to the spec.** Today's `SendButton` uses `bg-emerald-500`, but today's Toolbar icons use `text-teal-500`. The spec's §7.2 defaults both to teal, which would visually shift SendButton from emerald → teal. To preserve today's exact palette, the plan uses:

- `--cc-accent`, `--cc-accent-hover`, `--cc-accent-disabled`, `--cc-accent-text`, `--cc-focus-ring` → **emerald** family (preserves SendButton and progress-bar-submit colour).
- Rail tokens (`--cc-rail-icon`, `--cc-rail-icon-hover`, `--cc-rail-icon-active`, `--cc-rail-icon-active-bg`) → teal family (preserves rail icons today).
- **Rail active bar uses `--cc-rail-icon-active`**, not `--cc-accent`, so the teal stays in the rail. Spec §4.3 table ("active" row) is adjusted accordingly.

All other tokens keep the spec's defaults.

---

## File Structure

**Created:**
- `app/frontend/styles/theme.css`
- `app/frontend/features/Chat/Box/useEditorHasText.js`
- `app/frontend/features/Chat/Box/__tests__/useEditorHasText.test.jsx`
- `app/frontend/features/Chat/Box/useHoldGesture.js`
- `app/frontend/features/Chat/Box/__tests__/useHoldGesture.test.jsx`
- `app/frontend/features/Chat/Box/HoldStateContext.jsx`
- `app/frontend/features/Chat/Box/HoldProgressBar.jsx`
- `app/frontend/features/Chat/Box/__tests__/HoldProgressBar.test.jsx`
- `app/frontend/features/Chat/Box/ClearButton.jsx`
- `app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`
- `app/frontend/features/Chat/PanelShell.jsx`
- `app/frontend/features/Chat/__tests__/PanelShell.test.jsx`
- `app/frontend/features/Chat/QueuePanel/index.jsx`
- `app/frontend/features/Chat/QueuePanel/QueueList.jsx`
- `app/frontend/features/Chat/QueuePanel/__tests__/QueueList.test.jsx`
- `app/frontend/features/Chat/QueuePanel/__tests__/index.test.jsx`
- `app/frontend/features/Chat/OrdersPanel/index.jsx`
- `app/frontend/features/Chat/OrdersPanel/OrderList.jsx`
- `app/frontend/features/Chat/OrdersPanel/__tests__/OrderList.test.jsx`
- `app/frontend/features/Chat/OrdersPanel/__tests__/index.test.jsx`
- `app/frontend/features/Chat/ProvidersPanel/index.jsx`
- `app/frontend/features/Chat/ProvidersPanel/ProviderList.jsx`
- `app/frontend/features/Chat/ProvidersPanel/__tests__/ProviderList.test.jsx`
- `app/frontend/features/Chat/ProvidersPanel/__tests__/index.test.jsx`
- `app/frontend/features/Chat/AnalyticsPanel/index.jsx`
- `app/frontend/features/Chat/AnalyticsPanel/__tests__/index.test.jsx`
- `app/frontend/features/Chat/RightRail/index.jsx`
- `app/frontend/features/Chat/RightRail/RailIcon.jsx`
- `app/frontend/features/Chat/RightRail/CashRegisterIcon.jsx` (moved)
- `app/frontend/features/Chat/RightRail/QueueIcon.jsx` (moved)
- `app/frontend/features/Chat/RightRail/__tests__/index.test.jsx`
- `app/frontend/features/Chat/RightRail/__tests__/RailIcon.test.jsx`
- `app/frontend/features/Chat/__tests__/ChatPage.integration.test.jsx`

**Modified:**
- `app/frontend/styles/tailwind.css` (import theme.css, add `.cc-input-pill`, `.cc-panel` utilities)
- `app/frontend/features/Chat/Box/index.jsx` (drop Toolbar + FocusTrackerPlugin, wire new pieces, use token class)
- `app/frontend/features/Chat/Box/SendButton.jsx` (hold gesture + tokens)
- `app/frontend/features/Chat/Box/__tests__/index.test.jsx` (toolbar tests → hold/clear tests)
- `app/frontend/App.tsx` (add rail routes)
- `app/frontend/pages/ChatPage.tsx` (add `<RightRail/>`, responsive aside)

**Deleted (all in final cleanup task):**
- `app/frontend/features/Chat/Box/Toolbar.jsx`
- `app/frontend/features/Chat/Box/QueuedCustomersDropup.jsx`
- `app/frontend/features/Chat/Box/CheckingOutOrdersDropup.jsx`
- `app/frontend/features/Chat/Box/ProvidersDropup.jsx`
- `app/frontend/features/Chat/Box/FocusTrackerPlugin.jsx`
- `app/frontend/features/Chat/Box/__tests__/QueuedCustomersDropup.test.jsx` (replaced by `QueuePanel/__tests__/QueueList.test.jsx`)
- `app/frontend/features/Chat/Box/__tests__/CheckingOutOrdersDropup.test.jsx` (replaced by `OrdersPanel/__tests__/OrderList.test.jsx`)
- `app/frontend/features/Chat/Box/__tests__/ProvidersDropup.test.jsx` (replaced by `ProvidersPanel/__tests__/ProviderList.test.jsx`)
- `app/frontend/features/Chat/Box/CashRegisterIcon.jsx` (moved to `RightRail/`)
- `app/frontend/features/Chat/Box/QueueIcon.jsx` (moved to `RightRail/`)

---

## Conventions

**Commands all agents should run:**
```bash
npm test -- --testPathPattern=<path>         # single file
npm test                                     # full suite
npm run lint:js -- --fix                     # lint fix
npm run lint:css                             # css lint
```

**Commit cadence:** one commit per task (at the end). Task titles use gitmoji conventions (this repo's style — see recent commits).

**Pre-flight for every new file:** follow existing patterns from adjacent files (double-quoted strings, no trailing semicolons in some files — match the neighbour; two-space indent; `export function` form).

---

## Task 1: Create theme.css with all CSS variable tokens

**Files:**
- Create: `app/frontend/styles/theme.css`
- Modify: `app/frontend/styles/tailwind.css` (import theme.css; add utility classes)
- No test — CSS values are not unit-testable meaningfully. Visual correctness is verified at task 9 (ChatBox) when tokens are consumed.

- [ ] **Step 1: Create `app/frontend/styles/theme.css`**

```css
/* theme.css — design tokens for Chat right-rail redesign.
 * Values replicate today's palette exactly. Dark-mode variants declared under .dark
 * (Tailwind v4 custom-variant; see tailwind.css). Tokens omitted from .dark inherit
 * from :root.
 */

:root {
  /* ── Rail ─────────────────────────────── */
  --cc-rail-bg:              theme(colors.zinc.50);
  --cc-rail-border:          theme(colors.zinc.200);
  --cc-rail-icon:            theme(colors.teal.500);
  --cc-rail-icon-muted:      theme(colors.zinc.400);
  --cc-rail-icon-hover:      theme(colors.teal.600);
  --cc-rail-icon-hover-bg:   theme(colors.zinc.100);
  --cc-rail-icon-active:     theme(colors.teal.600);
  --cc-rail-icon-active-bg:  theme(colors.teal.50);

  /* ── Badges ───────────────────────────── */
  --cc-badge-bg:             theme(colors.red.400);
  --cc-badge-text:           theme(colors.white);

  /* ── Panels (aside) ───────────────────── */
  --cc-panel-bg:             theme(colors.white);
  --cc-panel-border:         theme(colors.zinc.200);
  --cc-panel-divider:        theme(colors.zinc.200 / 60%);
  --cc-panel-header-text:    theme(colors.zinc.500);
  --cc-panel-empty-text:     theme(colors.zinc.400);

  /* ── App shell (only what this spec touches) ─ */
  --cc-app-bg:               theme(colors.zinc.50);

  /* ── Input pill / ChatBox ─────────────── */
  --cc-input-bg:             theme(colors.zinc.100);
  --cc-input-border:         theme(colors.zinc.700);
  --cc-input-border-focus:   theme(colors.teal.500);
  --cc-input-text:           theme(colors.zinc.900);
  --cc-input-placeholder:    theme(colors.zinc.400);
  --cc-input-icon-muted:     theme(colors.zinc.400);
  --cc-input-icon-hover-bg:  theme(colors.zinc.200);

  /* ── Accent — SendButton, focus-ring, submit-hold progress bar ─ */
  --cc-accent:               theme(colors.emerald.500);
  --cc-accent-hover:         theme(colors.emerald.600);
  --cc-accent-disabled:      theme(colors.emerald.300);
  --cc-accent-text:          theme(colors.white);
  --cc-focus-ring:           theme(colors.emerald.500 / 40%);

  /* ── Danger — clear-button hover, clear-hold progress bar ─ */
  --cc-danger:               theme(colors.red.400);
}

.dark {
  --cc-rail-bg:              theme(colors.zinc.900);
  --cc-rail-border:          theme(colors.zinc.800);
  --cc-rail-icon:            theme(colors.teal.400);
  --cc-rail-icon-muted:      theme(colors.zinc.500);
  --cc-rail-icon-hover:      theme(colors.teal.300);
  --cc-rail-icon-hover-bg:   theme(colors.zinc.800);
  --cc-rail-icon-active:     theme(colors.teal.300);
  --cc-rail-icon-active-bg:  theme(colors.teal.900 / 40%);

  --cc-panel-bg:             theme(colors.zinc.800);
  --cc-panel-border:         theme(colors.zinc.700);
  --cc-panel-divider:        theme(colors.zinc.700 / 60%);
  --cc-panel-header-text:    theme(colors.zinc.400);
  --cc-panel-empty-text:     theme(colors.zinc.500);

  --cc-app-bg:               theme(colors.zinc.900);

  --cc-input-bg:             theme(colors.zinc.800);
  --cc-input-border:         theme(colors.zinc.700);
  --cc-input-border-focus:   theme(colors.teal.400);
  --cc-input-text:           theme(colors.white);
  --cc-input-placeholder:    theme(colors.zinc.500);
  --cc-input-icon-muted:     theme(colors.zinc.500);
  --cc-input-icon-hover-bg:  theme(colors.zinc.700 / 50%);

  --cc-accent-hover:         theme(colors.emerald.400);
  --cc-accent-disabled:      theme(colors.emerald.800);
  --cc-focus-ring:           theme(colors.emerald.400 / 50%);

  /* Tokens omitted here inherit from :root:
     --cc-badge-bg, --cc-badge-text, --cc-accent, --cc-accent-text, --cc-danger */
}

/* Reusable consumer classes.
 * cc-input-pill: ChatBox outer flex container.
 * cc-panel:      aside panel surface.
 */
@layer components {
  .cc-input-pill {
    background: var(--cc-input-bg);
    border: 1px solid var(--cc-input-border);
    transition: border-color 150ms;
  }
  .cc-input-pill:focus-within {
    border-color: var(--cc-input-border-focus);
  }
  .cc-panel {
    background: var(--cc-panel-bg);
    border: 1px solid var(--cc-panel-border);
  }
}
```

- [ ] **Step 2: Import theme.css from `app/frontend/styles/tailwind.css`**

Add after the existing `@import 'tailwindcss';` + `@plugin` + `@config` + `@custom-variant dark …` lines and before `@theme { … }`:

```css
@import 'tailwindcss';
@plugin '@tailwindcss/typography';
@config '../typography.ts';
@custom-variant dark (&:where(.dark, .dark *));

@import './theme.css';     /* NEW */

@theme {
  /* … existing contents unchanged … */
}
```

- [ ] **Step 3: Verify CSS compiles**

Run: `npm run lint:css`
Expected: 0 errors touching theme.css (warnings on existing unrelated files OK).

Run: `npx tailwindcss -i app/frontend/styles/tailwind.css -o /tmp/tailwind-compiled.css 2>&1 | head -50`
Expected: no errors. If tailwindcss-cli isn't available, skip — it'll be verified when the dev server runs.

- [ ] **Step 4: Commit**

```bash
git add app/frontend/styles/theme.css app/frontend/styles/tailwind.css
git commit -m "✨ Introduce CSS-variable design tokens for chat rail + ChatBox

Adds :root + .dark variants replicating today's palette exactly and two
utility classes (.cc-input-pill, .cc-panel). Consumers wire up in follow-up
commits; no visible diff yet."
```

---

## Task 2: Extract `useEditorHasText` hook

**Files:**
- Create: `app/frontend/features/Chat/Box/useEditorHasText.js`
- Create: `app/frontend/features/Chat/Box/__tests__/useEditorHasText.test.jsx`

The hook already exists inline in `Box/Toolbar.jsx` (lines 16–29). Extract it so `ClearButton` can use it after Toolbar is deleted.

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/Box/__tests__/useEditorHasText.test.jsx`:

```jsx
import { act, renderHook } from "@testing-library/react"
import { mockEditor } from "@lexical/react/LexicalComposerContext"
import { useEditorHasText } from "../useEditorHasText"

function seedText(text) {
  const { $getRoot } = require("lexical")
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => text),
    clear: jest.fn(),
    append: jest.fn(),
  })
}

function flushLatestListener() {
  const listener = mockEditor.updateListeners[mockEditor.updateListeners.length - 1]
  act(() => { listener({ editorState: { read: (fn) => fn() } }) })
}

describe("useEditorHasText", () => {
  beforeEach(() => { jest.clearAllMocks() })

  it("returns false initially", () => {
    seedText("")
    const { result } = renderHook(() => useEditorHasText())
    expect(result.current).toBe(false)
  })

  it("returns true when editor has non-whitespace text", () => {
    seedText("hello")
    const { result } = renderHook(() => useEditorHasText())
    flushLatestListener()
    expect(result.current).toBe(true)
  })

  it("returns false for whitespace-only content", () => {
    seedText("   \n  ")
    const { result } = renderHook(() => useEditorHasText())
    flushLatestListener()
    expect(result.current).toBe(false)
  })

  it("registers an update listener on mount", () => {
    seedText("")
    renderHook(() => useEditorHasText())
    expect(mockEditor.registerUpdateListener).toHaveBeenCalled()
  })
})
```

- [ ] **Step 2: Run test — verify it fails with 'module not found'**

```bash
npm test -- --testPathPattern=useEditorHasText.test
```

Expected: FAIL — `Cannot find module '../useEditorHasText'`.

- [ ] **Step 3: Implement the hook**

`app/frontend/features/Chat/Box/useEditorHasText.js`:

```js
import { useEffect, useState } from "react"
import { $getRoot } from "lexical"
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"

export function useEditorHasText() {
  const [editor] = useLexicalComposerContext()
  const [hasText, setHasText] = useState(false)

  useEffect(() => {
    return editor.registerUpdateListener(({ editorState }) => {
      editorState.read(() => {
        setHasText($getRoot().getTextContent().trim().length > 0)
      })
    })
  }, [editor])

  return hasText
}
```

- [ ] **Step 4: Run test — verify PASS**

```bash
npm test -- --testPathPattern=useEditorHasText.test
```

Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/useEditorHasText.js \
        app/frontend/features/Chat/Box/__tests__/useEditorHasText.test.jsx
git commit -m "♻️ Extract useEditorHasText hook from Toolbar

Pure extraction — same behaviour, new home. Prepares for Toolbar deletion
and reuse by the inline ClearButton."
```

---

## Task 3: Create `useHoldGesture` hook

**Files:**
- Create: `app/frontend/features/Chat/Box/useHoldGesture.js`
- Create: `app/frontend/features/Chat/Box/__tests__/useHoldGesture.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/Box/__tests__/useHoldGesture.test.jsx`:

```jsx
import { act, renderHook } from "@testing-library/react"
import { useHoldGesture } from "../useHoldGesture"

function fireRAF() {
  const callbacks = window.__rafQueue || []
  window.__rafQueue = []
  callbacks.forEach((cb) => cb(performance.now()))
}

describe("useHoldGesture", () => {
  beforeEach(() => {
    jest.useFakeTimers()
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"))
    window.__rafQueue = []
    window.requestAnimationFrame = jest.fn((cb) => {
      window.__rafQueue.push(cb)
      return window.__rafQueue.length
    })
    window.cancelAnimationFrame = jest.fn()
  })

  afterEach(() => {
    jest.useRealTimers()
    delete window.__rafQueue
  })

  it("starts with progress 0 and action 'idle'", () => {
    const onComplete = jest.fn()
    const { result } = renderHook(() => useHoldGesture({ duration: 1000, onComplete }))
    expect(result.current.progress).toBe(0)
    expect(result.current.action).toBe("idle")
  })

  it("advances progress on RAF while held", () => {
    const onComplete = jest.fn()
    const { result } = renderHook(() => useHoldGesture({ duration: 1000, onComplete }))

    act(() => { result.current.handlers.onPointerDown({ preventDefault: jest.fn() }) })
    act(() => { jest.advanceTimersByTime(500); fireRAF() })

    expect(result.current.progress).toBeGreaterThan(0.4)
    expect(result.current.progress).toBeLessThanOrEqual(0.6)
    expect(result.current.action).toBe("holding")
    expect(onComplete).not.toHaveBeenCalled()
  })

  it("fires onComplete once when duration elapses", () => {
    const onComplete = jest.fn()
    const { result } = renderHook(() => useHoldGesture({ duration: 1000, onComplete }))

    act(() => { result.current.handlers.onPointerDown({ preventDefault: jest.fn() }) })
    act(() => { jest.advanceTimersByTime(1001); fireRAF() })

    expect(onComplete).toHaveBeenCalledTimes(1)
    expect(result.current.progress).toBe(0)
    expect(result.current.action).toBe("idle")
  })

  it("cancels and resets progress on pointer up before completion", () => {
    const onComplete = jest.fn()
    const { result } = renderHook(() => useHoldGesture({ duration: 1000, onComplete }))

    act(() => { result.current.handlers.onPointerDown({ preventDefault: jest.fn() }) })
    act(() => { jest.advanceTimersByTime(400); fireRAF() })
    act(() => { result.current.handlers.onPointerUp({ preventDefault: jest.fn() }) })

    expect(onComplete).not.toHaveBeenCalled()
    expect(result.current.progress).toBe(0)
    expect(result.current.action).toBe("idle")
  })

  it("cancels on pointer leave", () => {
    const onComplete = jest.fn()
    const { result } = renderHook(() => useHoldGesture({ duration: 1000, onComplete }))

    act(() => { result.current.handlers.onPointerDown({ preventDefault: jest.fn() }) })
    act(() => { jest.advanceTimersByTime(300); fireRAF() })
    act(() => { result.current.handlers.onPointerLeave({ preventDefault: jest.fn() }) })

    expect(onComplete).not.toHaveBeenCalled()
    expect(result.current.progress).toBe(0)
  })

  it("cancels on pointer cancel", () => {
    const onComplete = jest.fn()
    const { result } = renderHook(() => useHoldGesture({ duration: 1000, onComplete }))

    act(() => { result.current.handlers.onPointerDown({ preventDefault: jest.fn() }) })
    act(() => { jest.advanceTimersByTime(300); fireRAF() })
    act(() => { result.current.handlers.onPointerCancel({ preventDefault: jest.fn() }) })

    expect(onComplete).not.toHaveBeenCalled()
    expect(result.current.progress).toBe(0)
  })

  it("disabled=true is a no-op on pointer down", () => {
    const onComplete = jest.fn()
    const { result } = renderHook(() =>
      useHoldGesture({ duration: 1000, onComplete, disabled: true }),
    )

    act(() => { result.current.handlers.onPointerDown({ preventDefault: jest.fn() }) })
    act(() => { jest.advanceTimersByTime(1200); fireRAF() })

    expect(onComplete).not.toHaveBeenCalled()
    expect(result.current.progress).toBe(0)
    expect(result.current.action).toBe("idle")
  })
})
```

- [ ] **Step 2: Run test — verify it fails**

```bash
npm test -- --testPathPattern=useHoldGesture.test
```

Expected: FAIL — module not found.

- [ ] **Step 3: Implement the hook**

`app/frontend/features/Chat/Box/useHoldGesture.js`:

```js
import { useCallback, useEffect, useRef, useState } from "react"

/**
 * useHoldGesture — pointer-only hold-to-confirm primitive.
 *
 * Starts a RAF loop on pointer-down that advances `progress` from 0 → 1
 * over `duration` ms. Calls `onComplete` once when progress reaches 1.
 * Cancels and resets on pointer up / leave / cancel before completion.
 */
export function useHoldGesture({ duration = 1000, onComplete, disabled = false } = {}) {
  const [progress, setProgress] = useState(0)
  const [action, setAction] = useState("idle")
  const startRef = useRef(null)
  const rafRef = useRef(null)
  const onCompleteRef = useRef(onComplete)
  onCompleteRef.current = onComplete

  const cancel = useCallback(() => {
    if (rafRef.current != null) {
      cancelAnimationFrame(rafRef.current)
      rafRef.current = null
    }
    startRef.current = null
    setProgress(0)
    setAction("idle")
  }, [])

  const tick = useCallback(() => {
    if (startRef.current == null) return
    const elapsed = Date.now() - startRef.current
    const p = Math.min(elapsed / duration, 1)
    setProgress(p)
    if (p >= 1) {
      const fire = onCompleteRef.current
      cancel()
      if (fire) fire()
      return
    }
    rafRef.current = requestAnimationFrame(tick)
  }, [duration, cancel])

  const onPointerDown = useCallback(
    (e) => {
      if (disabled) return
      e?.preventDefault?.()
      startRef.current = Date.now()
      setAction("holding")
      rafRef.current = requestAnimationFrame(tick)
    },
    [disabled, tick],
  )

  const onPointerUp = useCallback(
    (e) => {
      e?.preventDefault?.()
      if (startRef.current != null) cancel()
    },
    [cancel],
  )

  const onPointerLeave = useCallback(() => { if (startRef.current != null) cancel() }, [cancel])
  const onPointerCancel = useCallback(() => { if (startRef.current != null) cancel() }, [cancel])

  useEffect(() => cancel, [cancel])

  return {
    progress,
    action,
    isActive: action === "holding",
    handlers: { onPointerDown, onPointerUp, onPointerLeave, onPointerCancel },
  }
}
```

- [ ] **Step 4: Run test — verify PASS**

```bash
npm test -- --testPathPattern=useHoldGesture.test
```

Expected: PASS (7 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/useHoldGesture.js \
        app/frontend/features/Chat/Box/__tests__/useHoldGesture.test.jsx
git commit -m "✨ Add useHoldGesture hook for press-and-hold confirmation

Shared primitive used next by SendButton and ClearButton. RAF-driven progress,
pointer-only (keyboard left untouched), cancel on up/leave/cancel."
```

---

## Task 4: Create `HoldStateContext`

**Files:**
- Create: `app/frontend/features/Chat/Box/HoldStateContext.jsx`
- No standalone test — exercised via HoldProgressBar + ChatBox tests.

- [ ] **Step 1: Implement the context**

`app/frontend/features/Chat/Box/HoldStateContext.jsx`:

```jsx
import { createContext, useContext, useMemo, useState } from "react"

/**
 * HoldStateContext — shared between ClearButton, SendButton, and HoldProgressBar
 * inside a single ChatBox. Only one hold can be active at a time.
 *
 * value:
 *   active: 'idle' | 'submit' | 'clear'
 *   progress: 0..1
 *   setHoldState({ active, progress }): setter passed to buttons
 */
const HoldStateContext = createContext({
  active: "idle",
  progress: 0,
  setHoldState: () => {},
})

export function HoldStateProvider({ children }) {
  const [state, setState] = useState({ active: "idle", progress: 0 })
  const value = useMemo(
    () => ({ ...state, setHoldState: setState }),
    [state],
  )
  return <HoldStateContext.Provider value={value}>{children}</HoldStateContext.Provider>
}

export function useHoldState() {
  return useContext(HoldStateContext)
}
```

- [ ] **Step 2: Commit**

```bash
git add app/frontend/features/Chat/Box/HoldStateContext.jsx
git commit -m "✨ Add HoldStateContext

Wires ClearButton, SendButton, and HoldProgressBar so only one hold is
active at a time and the bar can reflect which action is firing."
```

---

## Task 5: Create `HoldProgressBar`

**Files:**
- Create: `app/frontend/features/Chat/Box/HoldProgressBar.jsx`
- Create: `app/frontend/features/Chat/Box/__tests__/HoldProgressBar.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/Box/__tests__/HoldProgressBar.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react"
import { HoldStateContext } from "../HoldStateContext"
import { HoldProgressBar } from "../HoldProgressBar"

function renderBar(state) {
  return render(
    <HoldStateContext.Provider value={{ ...state, setHoldState: jest.fn() }}>
      <HoldProgressBar />
    </HoldStateContext.Provider>,
  )
}

describe("HoldProgressBar", () => {
  it("renders nothing when idle", () => {
    const { container } = renderBar({ active: "idle", progress: 0 })
    expect(container).toBeEmptyDOMElement()
  })

  it("renders a progressbar when submit is active", () => {
    renderBar({ active: "submit", progress: 0.5 })
    const bar = screen.getByRole("progressbar")
    expect(bar).toBeInTheDocument()
    expect(bar).toHaveAttribute("data-action", "submit")
    expect(bar).toHaveAttribute("aria-valuenow", "50")
  })

  it("renders a progressbar when clear is active", () => {
    renderBar({ active: "clear", progress: 0.3 })
    const bar = screen.getByRole("progressbar")
    expect(bar).toHaveAttribute("data-action", "clear")
    expect(bar).toHaveAttribute("aria-valuenow", "30")
  })

  it("rounds progress to the nearest integer percent for aria-valuenow", () => {
    renderBar({ active: "submit", progress: 0.836 })
    expect(screen.getByRole("progressbar")).toHaveAttribute("aria-valuenow", "84")
  })

  it("caps aria-valuenow at 100", () => {
    renderBar({ active: "submit", progress: 1.2 })
    expect(screen.getByRole("progressbar")).toHaveAttribute("aria-valuenow", "100")
  })
})
```

Note: `HoldStateContext` is not exported by name in Task 4 — add the named export now so tests can inject a provider directly.

- [ ] **Step 2: Update HoldStateContext to also export the context itself**

Edit `app/frontend/features/Chat/Box/HoldStateContext.jsx`:

Change:
```jsx
const HoldStateContext = createContext({ ... })
```

to:
```jsx
export const HoldStateContext = createContext({ ... })
```

(The default export `HoldStateProvider` and `useHoldState` stay the same.)

- [ ] **Step 3: Run test — verify it fails**

```bash
npm test -- --testPathPattern=HoldProgressBar.test
```

Expected: FAIL — module not found.

- [ ] **Step 4: Implement the bar**

`app/frontend/features/Chat/Box/HoldProgressBar.jsx`:

```jsx
import { useHoldState } from "./HoldStateContext"

const LABELS = { submit: "Sending", clear: "Clearing" }

export function HoldProgressBar() {
  const { active, progress } = useHoldState()
  if (active === "idle") return null

  const percent = Math.min(Math.max(Math.round(progress * 100), 0), 100)
  const color = active === "clear" ? "var(--cc-danger)" : "var(--cc-accent)"

  return (
    <div
      role="progressbar"
      data-action={active}
      aria-label={LABELS[active]}
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={percent}
      className="pointer-events-none absolute top-0 left-0 h-[2px] rounded-t-2xl transition-[width] duration-75 ease-linear"
      style={{ width: `${percent}%`, background: color }}
    />
  )
}
```

- [ ] **Step 5: Run test — verify PASS**

```bash
npm test -- --testPathPattern=HoldProgressBar.test
```

Expected: PASS (5 tests).

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/Box/HoldProgressBar.jsx \
        app/frontend/features/Chat/Box/HoldStateContext.jsx \
        app/frontend/features/Chat/Box/__tests__/HoldProgressBar.test.jsx
git commit -m "✨ Add HoldProgressBar + export HoldStateContext

Thin consumer of HoldStateContext. Renders nothing when idle; absolutely
positioned 2px bar at the top of the input pill, coloured by action
(--cc-accent for submit, --cc-danger for clear)."
```

---

## Task 6: Create `ClearButton`

**Files:**
- Create: `app/frontend/features/Chat/Box/ClearButton.jsx`
- Create: `app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`:

```jsx
import { act, render, screen } from "@testing-library/react"
import { useEffect } from "react"
import { mockEditor } from "@lexical/react/LexicalComposerContext"
import { HoldStateProvider } from "../HoldStateContext"
import { ClearButton } from "../ClearButton"

function seedText(text) {
  const { $getRoot } = require("lexical")
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => text),
    clear: jest.fn(),
    append: jest.fn(),
  })
}

function flushUpdateListeners() {
  mockEditor.updateListeners.forEach((l) => {
    act(() => { l({ editorState: { read: (fn) => fn() } }) })
  })
}

function renderButton() {
  return render(
    <HoldStateProvider>
      <ClearButton />
    </HoldStateProvider>,
  )
}

describe("ClearButton", () => {
  beforeEach(() => {
    jest.useFakeTimers()
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"))
    window.__rafQueue = []
    window.requestAnimationFrame = jest.fn((cb) => {
      window.__rafQueue.push(cb)
      return window.__rafQueue.length
    })
    window.cancelAnimationFrame = jest.fn()
    jest.clearAllMocks()
  })

  afterEach(() => {
    jest.useRealTimers()
  })

  it("renders nothing when editor is empty", () => {
    seedText("")
    renderButton()
    flushUpdateListeners()
    expect(screen.queryByRole("button")).not.toBeInTheDocument()
  })

  it("renders a button when editor has text", () => {
    seedText("hello")
    renderButton()
    flushUpdateListeners()
    expect(screen.getByRole("button", { name: /clear/i })).toBeInTheDocument()
  })

  it("does not clear editor on single pointer-down release", () => {
    seedText("hello")
    renderButton()
    flushUpdateListeners()

    const btn = screen.getByRole("button", { name: /clear/i })
    act(() => { btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true })) })
    act(() => { jest.advanceTimersByTime(200) })
    act(() => { btn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true })) })

    expect(mockEditor.update).not.toHaveBeenCalled()
  })

  it("clears editor after a 1000ms hold", () => {
    seedText("hello")
    renderButton()
    flushUpdateListeners()

    const btn = screen.getByRole("button", { name: /clear/i })
    act(() => { btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true })) })
    act(() => {
      jest.advanceTimersByTime(1100)
      const cbs = window.__rafQueue
      window.__rafQueue = []
      cbs.forEach((cb) => cb(performance.now()))
    })

    expect(mockEditor.update).toHaveBeenCalled()
    expect(mockEditor.focus).toHaveBeenCalled()
  })
})
```

- [ ] **Step 2: Run — verify failure (module not found)**

```bash
npm test -- --testPathPattern=ClearButton.test
```

Expected: FAIL.

- [ ] **Step 3: Implement the button**

`app/frontend/features/Chat/Box/ClearButton.jsx`:

```jsx
import { useCallback, useEffect } from "react"
import { $getRoot, $createParagraphNode } from "lexical"
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"
import { ClearChatIcon } from "./ClearChatIcon"
import { useEditorHasText } from "./useEditorHasText"
import { useHoldGesture } from "./useHoldGesture"
import { useHoldState } from "./HoldStateContext"

export function ClearButton() {
  const [editor] = useLexicalComposerContext()
  const hasText = useEditorHasText()
  const { setHoldState, active } = useHoldState()

  const onComplete = useCallback(() => {
    editor.update(() => {
      $getRoot().clear()
      $getRoot().append($createParagraphNode())
    })
    editor.focus()
  }, [editor])

  const { progress, action, handlers } = useHoldGesture({
    duration: 1000,
    onComplete,
    disabled: !hasText || (active !== "idle" && active !== "clear"),
  })

  useEffect(() => {
    if (action === "holding") setHoldState({ active: "clear", progress })
    else if (active === "clear") setHoldState({ active: "idle", progress: 0 })
  }, [action, progress, active, setHoldState])

  if (!hasText) return null

  const isHolding = action === "holding"

  return (
    <button
      type="button"
      aria-label="Hold to clear (1 second)"
      title="Hold to clear"
      className={`flex size-8 items-center justify-center rounded-lg transition ${isHolding ? "scale-95 opacity-80" : ""}`}
      style={{
        color: "var(--cc-input-icon-muted)",
        background: isHolding ? "var(--cc-input-icon-hover-bg)" : undefined,
      }}
      onMouseEnter={(e) => (e.currentTarget.style.color = "var(--cc-danger)")}
      onMouseLeave={(e) => (e.currentTarget.style.color = "var(--cc-input-icon-muted)")}
      {...handlers}
    >
      <ClearChatIcon className="size-5" />
    </button>
  )
}
```

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=ClearButton.test
```

Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/ClearButton.jsx \
        app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx
git commit -m "✨ Add inline ClearButton with hold-to-clear gesture

Consumes useEditorHasText + useHoldGesture + HoldStateContext. Invisible
when input empty, 1s hold clears editor, <1s release cancels."
```

---

## Task 7: Refactor `SendButton` to use hold gesture + tokens

**Files:**
- Modify: `app/frontend/features/Chat/Box/SendButton.jsx`
- Create: `app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx` (new — today there is no standalone SendButton test; behaviour currently covered by `Box/__tests__/index.test.jsx`).

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`:

```jsx
import { act, render, screen } from "@testing-library/react"
import { mockEditor } from "@lexical/react/LexicalComposerContext"
import { HoldStateProvider } from "../HoldStateContext"
import { SendButton } from "../SendButton"

function seedText(text) {
  const { $getRoot } = require("lexical")
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => text),
    clear: jest.fn(),
    append: jest.fn(),
  })
}

function flushUpdateListeners() {
  mockEditor.updateListeners.forEach((l) => {
    act(() => { l({ editorState: { read: (fn) => fn() } }) })
  })
}

function renderSend(props = {}) {
  return render(
    <HoldStateProvider>
      <SendButton {...props} />
    </HoldStateProvider>,
  )
}

function advanceAndFireRAF(ms) {
  act(() => {
    jest.advanceTimersByTime(ms)
    const cbs = window.__rafQueue
    window.__rafQueue = []
    cbs.forEach((cb) => cb(performance.now()))
  })
}

describe("SendButton", () => {
  beforeEach(() => {
    jest.useFakeTimers()
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"))
    window.__rafQueue = []
    window.requestAnimationFrame = jest.fn((cb) => {
      window.__rafQueue.push(cb)
      return window.__rafQueue.length
    })
    window.cancelAnimationFrame = jest.fn()
    jest.clearAllMocks()
  })

  afterEach(() => { jest.useRealTimers() })

  it("does not call onSubmit on a short press", () => {
    const onSubmit = jest.fn()
    seedText("hello")
    renderSend({ onSubmit })
    flushUpdateListeners()

    const btn = screen.getByRole("button")
    act(() => { btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true })) })
    advanceAndFireRAF(200)
    act(() => { btn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true })) })

    expect(onSubmit).not.toHaveBeenCalled()
  })

  it("calls onSubmit once after a 1000ms hold", () => {
    const onSubmit = jest.fn()
    seedText("hello world")
    renderSend({ onSubmit })
    flushUpdateListeners()

    const btn = screen.getByRole("button")
    act(() => { btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true })) })
    advanceAndFireRAF(1100)

    expect(onSubmit).toHaveBeenCalledTimes(1)
    expect(onSubmit).toHaveBeenCalledWith("hello world")
  })

  it("does not fire when input is empty (disabled)", () => {
    const onSubmit = jest.fn()
    seedText("")
    renderSend({ onSubmit })
    flushUpdateListeners()

    const btn = screen.getByRole("button")
    act(() => { btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true })) })
    advanceAndFireRAF(1100)

    expect(onSubmit).not.toHaveBeenCalled()
  })

  it("cancels when pointer leaves the button", () => {
    const onSubmit = jest.fn()
    seedText("hi")
    renderSend({ onSubmit })
    flushUpdateListeners()

    const btn = screen.getByRole("button")
    act(() => { btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true })) })
    advanceAndFireRAF(400)
    act(() => { btn.dispatchEvent(new PointerEvent("pointerleave", { bubbles: true })) })
    advanceAndFireRAF(800)

    expect(onSubmit).not.toHaveBeenCalled()
  })
})
```

- [ ] **Step 2: Run test — verify failure**

```bash
npm test -- --testPathPattern=SendButton.test
```

Expected: FAIL — most tests fail because today's SendButton fires on click.

- [ ] **Step 3: Rewrite `SendButton.jsx`**

Replace the entire file with:

```jsx
import { useCallback, useEffect } from "react"
import { $getRoot, $createParagraphNode } from "lexical"
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"
import { useEditorHasText } from "./useEditorHasText"
import { useHoldGesture } from "./useHoldGesture"
import { useHoldState } from "./HoldStateContext"

export function SendButton({ onSubmit = () => {} }) {
  const [editor] = useLexicalComposerContext()
  const hasText = useEditorHasText()
  const { setHoldState, active } = useHoldState()

  const onComplete = useCallback(() => {
    editor.update(() => {
      const text = $getRoot().getTextContent().trim()
      if (!text) return
      $getRoot().clear()
      $getRoot().append($createParagraphNode())
      onSubmit(text)
    })
  }, [editor, onSubmit])

  const { progress, action, handlers } = useHoldGesture({
    duration: 1000,
    onComplete,
    disabled: !hasText || (active !== "idle" && active !== "submit"),
  })

  useEffect(() => {
    if (action === "holding") setHoldState({ active: "submit", progress })
    else if (active === "submit") setHoldState({ active: "idle", progress: 0 })
  }, [action, progress, active, setHoldState])

  const isHolding = action === "holding"
  const disabled = !hasText

  return (
    <button
      type="button"
      aria-label="Hold to send (1 second)"
      title="Hold to send"
      disabled={disabled}
      className={`flex size-7 shrink-0 items-center justify-center rounded-full transition ${isHolding ? "scale-95 opacity-80" : ""}`}
      style={{
        background: disabled ? "var(--cc-accent-disabled)" : "var(--cc-accent)",
        color: "var(--cc-accent-text)",
      }}
      onMouseEnter={(e) => {
        if (!disabled && !isHolding) e.currentTarget.style.background = "var(--cc-accent-hover)"
      }}
      onMouseLeave={(e) => {
        if (!disabled) e.currentTarget.style.background = "var(--cc-accent)"
      }}
      {...handlers}
    >
      <svg viewBox="0 0 20 20" fill="currentColor" className="size-4 rotate-90">
        <path d="M10.894 2.553a1 1 0 0 0-1.788 0l-7 14a1 1 0 0 0 1.169 1.409l5-1.429A1 1 0 0 0 9 15.571V11a1 1 0 1 1 2 0v4.571a1 1 0 0 0 .725.962l5 1.428a1 1 0 0 0 1.17-1.408l-7-14Z" />
      </svg>
    </button>
  )
}
```

- [ ] **Step 4: Run test — verify PASS**

```bash
npm test -- --testPathPattern=SendButton.test
```

Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/SendButton.jsx \
        app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx
git commit -m "♻️ Rewrite SendButton with hold-to-send + theme tokens

1s hold gesture replaces click-to-send (pointer only; Enter via SubmitPlugin
still instant). Colours migrated to --cc-accent / --cc-accent-hover /
--cc-accent-disabled / --cc-accent-text."
```

---

## Task 8: Refactor `ChatBox/index.jsx`

**Files:**
- Modify: `app/frontend/features/Chat/Box/index.jsx`
- Modify: `app/frontend/features/Chat/Box/__tests__/index.test.jsx`

This task has the biggest single-file diff. It removes the Toolbar, FocusTrackerPlugin, showToolbar state, the outside-click effect, and justSubmittedRef; wires in `HoldStateProvider`, `HoldProgressBar`, the new `ClearButton`; and swaps hardcoded classes for `cc-input-pill`.

- [ ] **Step 1: Update tests first (TDD)**

Open `app/frontend/features/Chat/Box/__tests__/index.test.jsx`.

Delete the entire `describe("Toolbar", …)` block (lines ~584 through ~980). The individual unit tests for `ClearButton`, `SendButton`, and the dropup-bodies live in their own files now, and the extracted list specs will replace dropup-specific tests in Task 12, 14, 16.

Inside the remaining `describe("ChatBox", …)`, replace the `it("calls onSubmit when send button is clicked with text", …)` test with:

```jsx
it("does not submit on short press of send button", () => {
  const { $getRoot } = require("lexical")
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => "Hello"),
    clear: jest.fn(),
    append: jest.fn(),
  })
  const onSubmit = jest.fn()
  renderChatBox({ onSubmit })

  const sendBtn = screen.getByRole("button", { name: /hold to send/i })
  act(() => { sendBtn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true })) })
  act(() => { sendBtn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true })) })

  expect(onSubmit).not.toHaveBeenCalled()
})

it("renders no progress bar when idle", () => {
  renderChatBox()
  expect(screen.queryByRole("progressbar")).not.toBeInTheDocument()
})
```

Also update `it("renders the send button", …)` to `screen.getByRole("button", { name: /hold to send/i })`.

- [ ] **Step 2: Run the test file — confirm it fails**

```bash
npm test -- --testPathPattern=Chat/Box/__tests__/index.test
```

Expected: FAIL — current ChatBox renders the old toolbar/clickable send button.

- [ ] **Step 3: Rewrite `Box/index.jsx`**

Replace the entire file with:

```jsx
import { useCallback, useRef } from "react"
import { LexicalComposer } from "@lexical/react/LexicalComposer"
import { PlainTextPlugin } from "@lexical/react/LexicalPlainTextPlugin"
import { ContentEditable } from "@lexical/react/LexicalContentEditable"
import { HistoryPlugin } from "@lexical/react/LexicalHistoryPlugin"
import { LexicalErrorBoundary } from "@lexical/react/LexicalErrorBoundary"
import { SubmitPlugin } from "./SubmitPlugin"
import { FocusPlugin } from "./FocusPlugin"
import { SendButton } from "./SendButton"
import { ClearButton } from "./ClearButton"
import { HoldStateProvider } from "./HoldStateContext"
import { HoldProgressBar } from "./HoldProgressBar"
import { AutocompletePlugin } from "./AutocompletePlugin"
import { CyclingPlaceholder } from "./CyclingPlaceholder"

const initialConfig = {
  namespace: "ChatBox",
  onError: (error) => { throw error },
}

export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null)
  const placeholderRef = useRef(null)

  const handleSubmit = useCallback((text) => {
    onSubmit(text)
  }, [onSubmit])

  return (
    <div
      className={`sticky bottom-0 px-4 pb-3 ${className}`}
      style={{ background: "var(--cc-app-bg)" }}
    >
      <LexicalComposer initialConfig={initialConfig}>
        <HoldStateProvider>
          <div
            className="cc-input-pill relative flex items-end gap-2 rounded-2xl px-4 py-2"
            onClick={() => focusRef.current?.()}
          >
            <HoldProgressBar />
            <div
              className="relative flex-1 overflow-y-auto text-sm"
              style={{ color: "var(--cc-input-text)", maxHeight: "240px", minHeight }}
            >
              <AutocompletePlugin
                onActiveChange={(active) => {
                  if (placeholderRef.current) placeholderRef.current.style.display = active ? "none" : ""
                }}
              />
              <PlainTextPlugin
                contentEditable={
                  <ContentEditable
                    className="outline-none [&>p]:m-0"
                    aria-placeholder="Type a message..."
                    placeholder={<CyclingPlaceholder placeholderRef={placeholderRef} />}
                  />
                }
                ErrorBoundary={LexicalErrorBoundary}
              />
            </div>
            <HistoryPlugin />
            <FocusPlugin focusRef={focusRef} />
            <SubmitPlugin onSubmit={handleSubmit} />
            <ClearButton />
            <SendButton onSubmit={handleSubmit} />
          </div>
        </HoldStateProvider>
      </LexicalComposer>
    </div>
  )
}
```

Notable removals:
- `blurRef`, `containerRef`, `justSubmittedRef`, `showToolbar`, `handleFocusChange`, click-outside effect — all gone.
- `FocusTrackerPlugin` import — removed.
- `Toolbar` import — removed.
- Hardcoded `bg-zinc-100 dark:bg-zinc-800 border border-zinc-700 dark:border-zinc-700` → `cc-input-pill` utility class.
- `bg-zinc-50 dark:bg-zinc-900` on outer sticky wrapper → `var(--cc-app-bg)`.

- [ ] **Step 4: Run the test file — verify PASS**

```bash
npm test -- --testPathPattern=Chat/Box/__tests__/index.test
```

Expected: PASS (ChatBox + Autocomplete describes). Toolbar describe is gone.

- [ ] **Step 5: Run the full `Chat/Box` test folder — verify PASS across new + ported**

```bash
npm test -- --testPathPattern=Chat/Box
```

Expected: PASS for `index.test`, `useEditorHasText.test`, `useHoldGesture.test`, `HoldProgressBar.test`, `ClearButton.test`, `SendButton.test`, `useCommandTemplates.test`, `useTemplateMatches.test`. **Do not delete the dropup tests yet** — they still pass against the old dropup files (deletion comes in Task 20).

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/Box/index.jsx \
        app/frontend/features/Chat/Box/__tests__/index.test.jsx
git commit -m "♻️ Remove toolbar from ChatBox, wire hold-gesture buttons

Drops the focus-gated Toolbar, FocusTrackerPlugin, showToolbar state, outside-
click handling, and justSubmittedRef. Wraps children in HoldStateProvider
and renders HoldProgressBar at the top of the input pill. Surface classes
migrated to cc-input-pill + --cc-app-bg tokens."
```

---

## Task 9: Create `PanelShell`

**Files:**
- Create: `app/frontend/features/Chat/PanelShell.jsx`
- Create: `app/frontend/features/Chat/__tests__/PanelShell.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/__tests__/PanelShell.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react"
import { PanelShell } from "../PanelShell"

describe("PanelShell", () => {
  it("renders the title in the header", () => {
    render(<PanelShell title="Queue">body</PanelShell>)
    expect(screen.getByText("Queue")).toBeInTheDocument()
  })

  it("renders the count when provided", () => {
    render(<PanelShell title="Queue" count={3}>body</PanelShell>)
    expect(screen.getByText("3")).toBeInTheDocument()
  })

  it("omits the count when not provided", () => {
    render(<PanelShell title="Analytics">body</PanelShell>)
    expect(screen.queryByText(/\d+/)).not.toBeInTheDocument()
  })

  it("renders children in the body", () => {
    render(<PanelShell title="Queue"><div data-testid="kids">x</div></PanelShell>)
    expect(screen.getByTestId("kids")).toBeInTheDocument()
  })

  it("renders footer when provided", () => {
    render(
      <PanelShell title="Queue" footer={<div>FOOT</div>}>body</PanelShell>,
    )
    expect(screen.getByText("FOOT")).toBeInTheDocument()
  })

  it("does NOT render a close button (close lives in the rail)", () => {
    render(<PanelShell title="Queue">body</PanelShell>)
    expect(screen.queryByRole("button", { name: /close/i })).not.toBeInTheDocument()
  })
})
```

- [ ] **Step 2: Run — verify fail**

```bash
npm test -- --testPathPattern=PanelShell.test
```

Expected: FAIL.

- [ ] **Step 3: Implement PanelShell**

`app/frontend/features/Chat/PanelShell.jsx`:

```jsx
export function PanelShell({ title, count, footer, children }) {
  return (
    <div className="cc-panel flex h-full w-full flex-col overflow-hidden rounded-2xl">
      <div
        className="flex items-center justify-between px-4 py-2.5 border-b"
        style={{ borderColor: "var(--cc-panel-divider)" }}
      >
        <span
          className="text-xs font-semibold uppercase tracking-wider"
          style={{ color: "var(--cc-panel-header-text)" }}
        >
          {title}
        </span>
        {count != null && (
          <span className="text-xs font-bold" style={{ color: "var(--cc-accent)" }}>
            {count}
          </span>
        )}
      </div>

      <div className="flex-1 overflow-y-auto">{children}</div>

      {footer && (
        <div
          className="border-t"
          style={{ borderColor: "var(--cc-panel-divider)" }}
        >
          {footer}
        </div>
      )}
    </div>
  )
}
```

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=PanelShell.test
```

Expected: PASS (6 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/PanelShell.jsx \
        app/frontend/features/Chat/__tests__/PanelShell.test.jsx
git commit -m "✨ Add PanelShell — shared aside-panel wrapper

Three-slot layout (header, scrollable body, optional footer) using
--cc-panel-* tokens. No close affordance; close lives in the rail."
```

---

## Task 10: Extract `QueueList` + port dropup tests

**Files:**
- Create: `app/frontend/features/Chat/QueuePanel/QueueList.jsx`
- Create: `app/frontend/features/Chat/QueuePanel/__tests__/QueueList.test.jsx`

`QueueList` is a near-verbatim lift of `QueuedCustomersDropup.jsx` minus the outer `absolute bottom-full ... rounded-2xl ... shadow-xl` wrapper and minus the header (moved to PanelShell). Footer stats stay with the list and will be passed into PanelShell's footer slot by `QueuePanel/index.jsx`.

- [ ] **Step 1: Create the new test file by copying the existing one, then updating the import and wrapper expectations**

`app/frontend/features/Chat/QueuePanel/__tests__/QueueList.test.jsx`:

```jsx
import { render, screen, fireEvent } from "@testing-library/react"
import { List } from "immutable"
import { QueueList } from "../QueueList"

const NOW = new Date("2026-04-05T12:30:00.000+08:00").getTime()
const ago = (minutes) => new Date(NOW - minutes * 60 * 1000).toISOString()

const BOOKING_IN_SESSION = {
  queue_id: "Q-2",
  queue_status: "In session",
  customer_full_name: "Ben",
  customer_code: "CXXJ2",
  pro_full_name: "Perry Connelly",
  waiting_since: "",
  in_session_since: ago(10),
  service: "Hair coloring",
  position: 1,
}

const BOOKING_UPCOMING_NORMAL = {
  queue_id: "Q-1",
  queue_status: "Upcoming",
  customer_full_name: "Ana",
  customer_code: "CM1YE",
  pro_full_name: "",
  waiting_since: ago(5),
  in_session_since: "",
  service: "Haircut",
  position: 2,
}

const BOOKING_UPCOMING_WARNING = {
  queue_id: "Q-3",
  queue_status: "Upcoming",
  customer_full_name: "Carl",
  customer_code: "CM3AB",
  pro_full_name: "",
  waiting_since: ago(20),
  in_session_since: "",
  service: "Massage",
  position: 3,
}

const BOOKING_UPCOMING_URGENT = {
  queue_id: "Q-4",
  queue_status: "Upcoming",
  customer_full_name: "Diana",
  customer_code: "CM4CD",
  pro_full_name: "",
  waiting_since: ago(35),
  in_session_since: "",
  service: "Facial",
  position: 4,
}

function renderList(bookings = new List([BOOKING_IN_SESSION, BOOKING_UPCOMING_NORMAL])) {
  return render(<QueueList bookings={bookings} />)
}

describe("QueueList", () => {
  beforeEach(() => {
    jest.clearAllMocks()
    jest.spyOn(Date, "now").mockReturnValue(NOW)
    window.HTMLElement.prototype.scrollIntoView = jest.fn()
  })
  afterEach(() => { jest.restoreAllMocks() })

  describe("section grouping", () => {
    it("renders In session section when there are in-session bookings", () => {
      renderList()
      expect(screen.getByText("In session")).toBeInTheDocument()
    })
    it("renders Upcoming section when there are upcoming bookings", () => {
      renderList()
      expect(screen.getByText("Upcoming")).toBeInTheDocument()
    })
    it("omits In session when none", () => {
      renderList(new List([BOOKING_UPCOMING_NORMAL]))
      expect(screen.queryByText("In session")).not.toBeInTheDocument()
    })
    it("omits Upcoming when none", () => {
      renderList(new List([BOOKING_IN_SESSION]))
      expect(screen.queryByText("Upcoming")).not.toBeInTheDocument()
    })
  })

  describe("booking row content", () => {
    it("shows customer full name", () => {
      renderList()
      expect(screen.getByText("Ben")).toBeInTheDocument()
      expect(screen.getByText("Ana")).toBeInTheDocument()
    })
    it("shows customer code", () => {
      renderList()
      expect(screen.getByText("CXXJ2")).toBeInTheDocument()
    })
    it("shows service name", () => {
      renderList()
      expect(screen.getByText("Hair coloring")).toBeInTheDocument()
      expect(screen.getByText("Haircut")).toBeInTheDocument()
    })
    it("shows pro full name when present", () => {
      renderList()
      expect(screen.getByText("Perry Connelly")).toBeInTheDocument()
    })
    it("hides pro name when empty", () => {
      renderList(new List([BOOKING_UPCOMING_NORMAL]))
      expect(screen.queryByText("Perry Connelly")).not.toBeInTheDocument()
    })
    it("shows position number", () => {
      renderList(new List([BOOKING_IN_SESSION]))
      expect(screen.getByText("#1")).toBeInTheDocument()
    })
  })

  describe("waiting time warning", () => {
    it("no warning under 15 minutes", () => {
      renderList(new List([BOOKING_UPCOMING_NORMAL]))
      expect(screen.queryByText(/^\d+m$/)).not.toBeInTheDocument()
    })
    it("warning 15–29m", () => {
      renderList(new List([BOOKING_UPCOMING_WARNING]))
      expect(screen.getByText("20m")).toBeInTheDocument()
    })
    it("urgent ≥30m", () => {
      renderList(new List([BOOKING_UPCOMING_URGENT]))
      expect(screen.getByText("35m")).toBeInTheDocument()
    })
    it("never shows on in-session rows", () => {
      renderList(new List([BOOKING_IN_SESSION]))
      expect(screen.queryByText(/^\d+m$/)).not.toBeInTheDocument()
    })
  })

  describe("empty state", () => {
    it("renders 'No one in queue' when bookings is empty", () => {
      render(<QueueList bookings={new List([])} />)
      expect(screen.getByText(/no one in queue/i)).toBeInTheDocument()
    })
  })
})
```

- [ ] **Step 2: Run — verify fail**

```bash
npm test -- --testPathPattern=QueuePanel/__tests__/QueueList.test
```

Expected: FAIL — module not found.

- [ ] **Step 3: Implement `QueueList`**

`app/frontend/features/Chat/QueuePanel/QueueList.jsx`:

```jsx
import { formatTime, formatDuration } from "../Box/timeUtils"

const WARN_MINUTES = 15
const URGENT_MINUTES = 30

function waitingMinutes(isoString) {
  if (!isoString) return 0
  return Math.floor((Date.now() - new Date(isoString).getTime()) / 60000)
}

function SectionHeader({ label, count }) {
  return (
    <div
      className="px-4 py-1.5 flex items-center gap-2 border-b"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <span
        className="text-[10px] font-semibold uppercase tracking-wider"
        style={{ color: "var(--cc-panel-header-text)" }}
      >
        {label}
      </span>
      <span
        className="text-[10px] font-bold"
        style={{ color: "var(--cc-panel-header-text)" }}
      >
        {count}
      </span>
    </div>
  )
}

function BookingRow({ booking }) {
  const isInSession = booking.queue_status === "In session"
  const waitingSince = booking.waiting_since
  const inSessionSince = booking.in_session_since
  const proName = booking.pro_full_name
  const mins = isInSession ? 0 : waitingMinutes(waitingSince)
  const isWarning = !isInSession && mins >= WARN_MINUTES && mins < URGENT_MINUTES
  const isUrgent = !isInSession && mins >= URGENT_MINUTES

  return (
    <div className={`px-4 py-2.5 flex items-start gap-3 border-b last:border-0 ${isUrgent ? "bg-red-50/60 dark:bg-red-900/10" : isWarning ? "bg-amber-50/50 dark:bg-amber-900/10" : ""}`}
         style={{ borderColor: "var(--cc-panel-divider)" }}>
      <span className={`flex-shrink-0 mt-[7px] size-2 rounded-full ${isInSession ? "bg-teal-500" : isUrgent ? "bg-red-400" : isWarning ? "bg-amber-400" : "bg-zinc-300 dark:bg-zinc-600"}`} />

      <div className="flex-1 min-w-0">
        <div className="flex items-center gap-2">
          <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
            {booking.customer_full_name}
          </span>
          <span className="flex-shrink-0 text-xs text-zinc-400 dark:text-zinc-500">
            {booking.customer_code}
          </span>
          {(isWarning || isUrgent) && (
            <span className={`flex-shrink-0 text-[10px] font-bold px-1.5 py-0.5 rounded-full ${isUrgent ? "bg-red-100 text-red-600 dark:bg-red-900/40 dark:text-red-400" : "bg-amber-100 text-amber-600 dark:bg-amber-900/40 dark:text-amber-400"}`}>
              {formatDuration(mins)}
            </span>
          )}
        </div>

        <span className="block text-xs text-zinc-500 dark:text-zinc-400 truncate mt-0.5">
          {booking.service}
        </span>

        <div className="flex items-center gap-1.5 mt-0.5">
          {proName && (
            <>
              <span className="text-xs text-zinc-400 dark:text-zinc-500 truncate">{proName}</span>
              <span className="text-zinc-300 dark:text-zinc-600">·</span>
            </>
          )}
          <span className={`text-[11px] ${isInSession ? "text-teal-500 dark:text-teal-400" : isUrgent ? "text-red-500 dark:text-red-400 font-medium" : isWarning ? "text-amber-500 dark:text-amber-400 font-medium" : "text-zinc-400 dark:text-zinc-500"}`}>
            {isInSession
              ? (inSessionSince ? `Since ${formatTime(inSessionSince)}` : "In session")
              : (waitingSince ? `Waiting since ${formatTime(waitingSince)}` : "Upcoming")}
          </span>
        </div>
      </div>

      <span className="flex-shrink-0 text-xs text-zinc-300 dark:text-zinc-600 mt-0.5">
        #{booking.position}
      </span>
    </div>
  )
}

export function QueueList({ bookings }) {
  const inSession = bookings.filter((b) => b.queue_status === "In session")
  const upcoming = bookings.filter((b) => b.queue_status === "Upcoming")

  if (bookings.size === 0) {
    return (
      <div
        className="flex items-center justify-center h-full py-12 text-sm"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        No one in queue
      </div>
    )
  }

  return (
    <div>
      {upcoming.size > 0 && (
        <>
          <SectionHeader label="Upcoming" count={upcoming.size} />
          {upcoming.toArray().map((b, i) => (
            <BookingRow key={b.queue_id ?? i} booking={b} />
          ))}
        </>
      )}
      {inSession.size > 0 && (
        <>
          <SectionHeader label="In session" count={inSession.size} />
          {inSession.toArray().map((b, i) => (
            <BookingRow key={b.queue_id ?? i} booking={b} />
          ))}
        </>
      )}
    </div>
  )
}
```

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=QueuePanel/__tests__/QueueList.test
```

Expected: PASS (15 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/QueuePanel/QueueList.jsx \
        app/frontend/features/Chat/QueuePanel/__tests__/QueueList.test.jsx
git commit -m "✨ Extract QueueList from QueuedCustomersDropup

Lifts the list body (section headers, rows, waiting-time warnings) into a
panel-friendly component. Adds empty state. Dropup file stays for now; gets
deleted at the end."
```

---

## Task 11: Create `QueuePanel` route handler

**Files:**
- Create: `app/frontend/features/Chat/QueuePanel/index.jsx`
- Create: `app/frontend/features/Chat/QueuePanel/__tests__/index.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/QueuePanel/__tests__/index.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react"
import { useEffect } from "react"
import { List } from "immutable"
import { CareAppProvider, useCareApp } from "../../CareAppContext"
import { QueuePanel } from "../index"

function ContextSeeder({ customers, children }) {
  const { setCustomers } = useCareApp()
  useEffect(() => { if (customers) setCustomers(customers) }, []) // eslint-disable-line react-hooks/exhaustive-deps
  return children
}

function renderPanel(customers) {
  return render(
    <CareAppProvider>
      <ContextSeeder customers={customers}>
        <QueuePanel />
      </ContextSeeder>
    </CareAppProvider>,
  )
}

function customerWith(bookings) {
  return { id: Math.random(), name: "c", bookings }
}

describe("QueuePanel", () => {
  it("shows 'Queue' title in the header", () => {
    renderPanel()
    expect(screen.getByText("Queue")).toBeInTheDocument()
  })

  it("shows empty state when no customers have upcoming/in-session bookings", () => {
    renderPanel(new List([]))
    expect(screen.getByText(/no one in queue/i)).toBeInTheDocument()
  })

  it("renders bookings from customers with matching queue_status", () => {
    const customers = new List([
      customerWith([{
        queue_id: "Q-1",
        queue_status: "Upcoming",
        customer_full_name: "Ana",
        customer_code: "CM1",
        pro_full_name: "",
        waiting_since: "2026-04-05T12:25:00+08:00",
        in_session_since: "",
        service: "Haircut",
        position: 1,
      }]),
    ])
    renderPanel(customers)
    expect(screen.getByText("Ana")).toBeInTheDocument()
  })

  it("does not render a close button in the header", () => {
    renderPanel()
    expect(screen.queryByRole("button", { name: /close/i })).not.toBeInTheDocument()
  })
})
```

- [ ] **Step 2: Run — verify fail**

```bash
npm test -- --testPathPattern=QueuePanel/__tests__/index.test
```

Expected: FAIL.

- [ ] **Step 3: Implement `QueuePanel`**

`app/frontend/features/Chat/QueuePanel/index.jsx`:

```jsx
import { useMemo } from "react"
import { PanelShell } from "../PanelShell"
import { useCareApp, filterCustomersByBookings } from "../CareAppContext"
import { QueueList } from "./QueueList"

export function QueuePanel() {
  const { customers } = useCareApp()

  const bookings = useMemo(
    () => filterCustomersByBookings(customers, ["Upcoming", "In session"], (b, _c) => b),
    [customers],
  )

  return (
    <PanelShell title="Queue" count={bookings.size > 0 ? bookings.size : undefined}>
      <QueueList bookings={bookings} />
    </PanelShell>
  )
}
```

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=QueuePanel/__tests__/index.test
```

Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/QueuePanel/index.jsx \
        app/frontend/features/Chat/QueuePanel/__tests__/index.test.jsx
git commit -m "✨ Add QueuePanel — aside route handler for /queue

Reads customers from CareAppContext, filters to Upcoming/In session bookings,
renders inside PanelShell. Count omitted when zero."
```

---

## Task 12: Extract `OrderList` + port dropup tests

**Files:**
- Create: `app/frontend/features/Chat/OrdersPanel/OrderList.jsx`
- Create: `app/frontend/features/Chat/OrdersPanel/__tests__/OrderList.test.jsx`

- [ ] **Step 1: Write the failing test (ported from `CheckingOutOrdersDropup.test.jsx`)**

`app/frontend/features/Chat/OrdersPanel/__tests__/OrderList.test.jsx`:

```jsx
import { render, screen, fireEvent, within } from "@testing-library/react"
import { List } from "immutable"
import { OrderList } from "../OrderList"

const ORDER_1 = {
  id: 1,
  receipt_number: "ORD-2026-0001",
  status: "checking_out",
  total: { cents: 20000, currency_iso: "PHP" },
  customer: { name: "Mark", customer_code: "C8ELZ" },
  attendant: { name: "Theo" },
}

const ORDER_2 = {
  id: 2,
  receipt_number: "ORD-2026-0002",
  status: "checking_out",
  total: { cents: 40000, currency_iso: "PHP" },
  customer: { name: "William", customer_code: "CXXJ2" },
  attendant: { name: "Perry" },
}

function renderList(orders = new List([ORDER_1, ORDER_2]), onCheckout = jest.fn()) {
  return render(<OrderList orders={orders} onCheckout={onCheckout} />)
}

describe("OrderList", () => {
  beforeEach(() => { jest.clearAllMocks() })

  it("shows customer name for each order", () => {
    renderList()
    expect(screen.getByText("Mark")).toBeInTheDocument()
    expect(screen.getByText("William")).toBeInTheDocument()
  })

  it("shows receipt number for each order", () => {
    renderList()
    expect(screen.getByText("ORD-2026-0001")).toBeInTheDocument()
    expect(screen.getByText("ORD-2026-0002")).toBeInTheDocument()
  })

  it("starts with all rows unchecked and checkout button disabled", () => {
    renderList()
    expect(screen.getByRole("button", { name: "Checkout" })).toBeDisabled()
  })

  it("selects a row on click and enables checkout", () => {
    renderList()
    fireEvent.click(screen.getByText("Mark").closest("button"))
    expect(screen.getByRole("button", { name: "Checkout" })).not.toBeDisabled()
  })

  it("calls onCheckout with selected ids", () => {
    const onCheckout = jest.fn()
    renderList(undefined, onCheckout)

    fireEvent.click(screen.getByText("Mark").closest("button"))
    fireEvent.click(screen.getByRole("button", { name: "Checkout" }))

    expect(onCheckout).toHaveBeenCalled()
    const firstCallArg = onCheckout.mock.calls[0][0]
    const ids = Array.from(firstCallArg)
    expect(ids).toEqual([1])
  })

  it("shows empty state when no orders are given", () => {
    render(<OrderList orders={new List([])} onCheckout={jest.fn()} />)
    expect(screen.getByText(/no orders to check out/i)).toBeInTheDocument()
  })
})
```

- [ ] **Step 2: Run — verify fail**

```bash
npm test -- --testPathPattern=OrdersPanel/__tests__/OrderList.test
```

Expected: FAIL — module not found.

- [ ] **Step 3: Implement `OrderList`**

`app/frontend/features/Chat/OrdersPanel/OrderList.jsx`:

```jsx
import { useState } from "react"
import { formatMoney } from "../moneyUtils"

function Checkbox({ checked }) {
  return (
    <span
      className={`flex-shrink-0 flex size-4 items-center justify-center rounded border-2 transition`}
      style={{
        background: checked ? "var(--cc-accent)" : "transparent",
        borderColor: checked ? "var(--cc-accent)" : "var(--cc-panel-border)",
      }}
    >
      {checked && (
        <svg viewBox="0 0 16 16" fill="none" className="size-3">
          <path d="M3 8l3.5 3.5L13 4.5" stroke="white" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
        </svg>
      )}
    </span>
  )
}

export function OrderList({ orders, onCheckout }) {
  const [selectedIds, setSelectedIds] = useState(new Set())

  if (orders.size === 0) {
    return (
      <div
        className="flex items-center justify-center h-full py-12 text-sm"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        No orders to check out
      </div>
    )
  }

  function toggleOrder(id) {
    setSelectedIds((prev) => {
      const next = new Set(prev)
      next.has(id) ? next.delete(id) : next.add(id)
      return next
    })
  }

  const selectedTotal = orders
    .toArray()
    .filter((o) => selectedIds.has(o.id))
    .reduce((sum, o) => sum + o.total.cents, 0)

  const currencyIso = orders.first()?.total?.currency_iso ?? "PHP"
  const formattedSelectedTotal =
    selectedIds.size > 0 ? formatMoney({ cents: selectedTotal, currency_iso: currencyIso }) : null

  return (
    <div className="flex flex-col h-full">
      <div className="flex-1 overflow-y-auto">
        {orders.toArray().map((order) => (
          <button
            key={order.id}
            type="button"
            onClick={() => toggleOrder(order.id)}
            className="w-full flex items-center gap-3 px-4 py-2.5 text-left transition hover:bg-zinc-100/80 dark:hover:bg-zinc-700/50"
            style={{
              background: selectedIds.has(order.id) ? "color-mix(in oklch, var(--cc-accent) 10%, transparent)" : undefined,
            }}
          >
            <Checkbox checked={selectedIds.has(order.id)} />
            <span className="flex-1 min-w-0">
              <span className="block text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
                {order.customer?.name ?? "—"}
              </span>
              <span className="block text-xs text-zinc-400 dark:text-zinc-500">
                {order.receipt_number}
              </span>
            </span>
            <span
              className="flex-shrink-0 text-sm font-semibold"
              style={{ color: "var(--cc-accent)" }}
            >
              {formatMoney(order.total)}
            </span>
          </button>
        ))}
      </div>

      <div
        className="px-4 py-2.5 border-t flex items-center justify-end gap-3"
        style={{ borderColor: "var(--cc-panel-divider)" }}
      >
        {formattedSelectedTotal && (
          <span className="text-sm font-semibold text-zinc-600 dark:text-zinc-300">
            {formattedSelectedTotal}
          </span>
        )}
        <button
          type="button"
          disabled={selectedIds.size === 0}
          onClick={() => onCheckout(selectedIds)}
          className="px-4 py-1.5 rounded-xl text-sm font-semibold transition disabled:opacity-40 disabled:cursor-not-allowed"
          style={{
            background: selectedIds.size === 0 ? "var(--cc-accent-disabled)" : "var(--cc-accent)",
            color: "var(--cc-accent-text)",
          }}
        >
          Checkout
        </button>
      </div>
    </div>
  )
}
```

Note: the original dropup navigated internally; `OrderList` now emits `onCheckout(selectedIds)` to keep the component dumb. The wrapper `OrdersPanel` is responsible for navigation.

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=OrdersPanel/__tests__/OrderList.test
```

Expected: PASS (6 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/OrdersPanel/OrderList.jsx \
        app/frontend/features/Chat/OrdersPanel/__tests__/OrderList.test.jsx
git commit -m "✨ Extract OrderList from CheckingOutOrdersDropup

Lifts the checkbox list + footer checkout button. onCheckout is now a simple
callback (parent handles routing). Adds empty state. Palette migrated to
theme tokens."
```

---

## Task 13: Create `OrdersPanel` route handler

**Files:**
- Create: `app/frontend/features/Chat/OrdersPanel/index.jsx`
- Create: `app/frontend/features/Chat/OrdersPanel/__tests__/index.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/OrdersPanel/__tests__/index.test.jsx`:

```jsx
import { render, screen, fireEvent } from "@testing-library/react"
import { useEffect } from "react"
import { List } from "immutable"
import { MemoryRouter, Routes, Route, useLocation } from "react-router-dom"
import { CareAppProvider, useCareApp } from "../../CareAppContext"
import { OrdersPanel } from "../index"

function ContextSeeder({ orders, children }) {
  const { setOrders } = useCareApp()
  useEffect(() => { if (orders) setOrders(orders) }, []) // eslint-disable-line react-hooks/exhaustive-deps
  return children
}

function LocationProbe() {
  const loc = useLocation()
  return <div data-testid="loc">{loc.pathname}</div>
}

function renderPanel(orders) {
  return render(
    <MemoryRouter initialEntries={["/register"]}>
      <CareAppProvider>
        <ContextSeeder orders={orders}>
          <Routes>
            <Route path="/register" element={<><OrdersPanel /><LocationProbe /></>} />
            <Route path="/checkout/:orderIds" element={<LocationProbe />} />
          </Routes>
        </ContextSeeder>
      </CareAppProvider>
    </MemoryRouter>,
  )
}

const ORDER = {
  id: 7,
  receipt_number: "ORD-2026-0777",
  status: "checking_out",
  total: { cents: 1000, currency_iso: "PHP" },
  customer: { name: "Lila", customer_code: "CLILA" },
}

describe("OrdersPanel", () => {
  it("shows 'Register' title", () => {
    renderPanel(new List([ORDER]))
    expect(screen.getByText("Register")).toBeInTheDocument()
  })

  it("filters orders to checking_out", () => {
    const orders = new List([
      ORDER,
      { ...ORDER, id: 8, status: "draft", customer: { name: "Max" } },
    ])
    renderPanel(orders)
    expect(screen.getByText("Lila")).toBeInTheDocument()
    expect(screen.queryByText("Max")).not.toBeInTheDocument()
  })

  it("shows empty state when no checking_out orders", () => {
    renderPanel(new List([]))
    expect(screen.getByText(/no orders to check out/i)).toBeInTheDocument()
  })

  it("navigates to /checkout/:ids when Checkout is clicked", () => {
    renderPanel(new List([ORDER]))
    fireEvent.click(screen.getByText("Lila").closest("button"))
    fireEvent.click(screen.getByRole("button", { name: "Checkout" }))
    expect(screen.getByTestId("loc")).toHaveTextContent("/checkout/7")
  })
})
```

- [ ] **Step 2: Run — verify fail**

```bash
npm test -- --testPathPattern=OrdersPanel/__tests__/index.test
```

Expected: FAIL.

- [ ] **Step 3: Implement `OrdersPanel`**

`app/frontend/features/Chat/OrdersPanel/index.jsx`:

```jsx
import { useCallback, useMemo } from "react"
import { useNavigate } from "react-router-dom"
import { PanelShell } from "../PanelShell"
import { useCareApp, filterOrdersByStatus } from "../CareAppContext"
import { OrderList } from "./OrderList"

export function OrdersPanel() {
  const navigate = useNavigate()
  const { orders } = useCareApp()

  const checkingOut = useMemo(
    () => filterOrdersByStatus(orders, "checking_out"),
    [orders],
  )

  const handleCheckout = useCallback(
    (ids) => {
      const idList = Array.from(ids)
      if (idList.length === 0) return
      navigate(`/checkout/${idList.join(",")}`)
    },
    [navigate],
  )

  return (
    <PanelShell title="Register" count={checkingOut.size > 0 ? checkingOut.size : undefined}>
      <OrderList orders={checkingOut} onCheckout={handleCheckout} />
    </PanelShell>
  )
}
```

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=OrdersPanel/__tests__/index.test
```

Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/OrdersPanel/index.jsx \
        app/frontend/features/Chat/OrdersPanel/__tests__/index.test.jsx
git commit -m "✨ Add OrdersPanel — aside route handler for /register

Filters orders to checking_out, renders OrderList inside PanelShell.
onCheckout navigates to /checkout/:ids (existing flow preserved)."
```

---

## Task 14: Extract `ProviderList` + port dropup tests

**Files:**
- Create: `app/frontend/features/Chat/ProvidersPanel/ProviderList.jsx`
- Create: `app/frontend/features/Chat/ProvidersPanel/__tests__/ProviderList.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/ProvidersPanel/__tests__/ProviderList.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react"
import { List } from "immutable"
import { ProviderList } from "../ProviderList"

const PROVIDER_IN_SESSION = {
  id: "p1",
  name: "Theo Christiansen",
  code: "P9R7Y",
  availability: "busy",
  in_progress_queue: {
    position: 2,
    queue_id: "MRXiE",
    customer_full_name: "John",
    customer_code: "CM1YE",
    service: "Haircut",
    in_session_since: "2026-04-05T11:32:45+08:00",
    queue_status: "In session",
  },
}

const PROVIDER_AVAILABLE = {
  id: "p2",
  name: "Zenia Paucek",
  code: "PMWLK",
  availability: "available",
  in_progress_queue: null,
}

function renderList(providers = new List([PROVIDER_IN_SESSION, PROVIDER_AVAILABLE])) {
  return render(<ProviderList providers={providers} />)
}

describe("ProviderList", () => {
  it("renders In session section first when busy providers exist", () => {
    renderList()
    const sections = screen.getAllByText(/in session|available/i)
    expect(sections[0]).toHaveTextContent("In session")
  })

  it("renders provider names", () => {
    renderList()
    expect(screen.getByText("Theo Christiansen")).toBeInTheDocument()
    expect(screen.getByText("Zenia Paucek")).toBeInTheDocument()
  })

  it("renders current customer on busy providers", () => {
    renderList()
    expect(screen.getByText(/John/)).toBeInTheDocument()
  })

  it("renders empty state when no providers", () => {
    render(<ProviderList providers={new List([])} />)
    expect(screen.getByText(/no providers on duty/i)).toBeInTheDocument()
  })
})
```

- [ ] **Step 2: Run — verify fail**

```bash
npm test -- --testPathPattern=ProvidersPanel/__tests__/ProviderList.test
```

Expected: FAIL.

- [ ] **Step 3: Implement `ProviderList`**

`app/frontend/features/Chat/ProvidersPanel/ProviderList.jsx`:

```jsx
import { formatTime } from "../Box/timeUtils"

function SectionHeader({ label, count }) {
  return (
    <div
      className="px-4 py-1.5 flex items-center gap-2 border-b"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <span
        className="text-[10px] font-semibold uppercase tracking-wider"
        style={{ color: "var(--cc-panel-header-text)" }}
      >
        {label}
      </span>
      <span
        className="text-[10px] font-bold"
        style={{ color: "var(--cc-panel-header-text)" }}
      >
        {count}
      </span>
    </div>
  )
}

function ProviderRow({ provider }) {
  const isInSession = provider.availability === "busy"
  const queue = provider.in_progress_queue

  return (
    <div
      className="px-4 py-2.5 flex items-start gap-3 border-b last:border-0"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <span className={`flex-shrink-0 mt-[7px] size-2 rounded-full ${isInSession ? "bg-teal-500" : "bg-green-400"}`} />

      <div className="flex-1 min-w-0">
        <div className="flex items-center gap-2">
          <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
            {provider.name}
          </span>
          <span className="flex-shrink-0 text-xs text-zinc-400 dark:text-zinc-500">
            #{provider.code ?? provider.id}
          </span>
        </div>

        {isInSession && queue ? (
          <>
            <span className="block text-xs text-zinc-500 dark:text-zinc-400 truncate mt-0.5">
              {queue.customer_full_name}
              <span className="text-zinc-300 dark:text-zinc-600 mx-1">·</span>
              {queue.service}
            </span>
            <span className="block text-[11px] text-teal-500 dark:text-teal-400 mt-0.5">
              {queue.in_session_since ? `Since ${formatTime(queue.in_session_since)}` : "In session"}
            </span>
          </>
        ) : (
          <span className="block text-[11px] text-green-500 dark:text-green-400 mt-0.5">
            Available
          </span>
        )}
      </div>

      {isInSession && queue && (
        <span className="flex-shrink-0 text-xs text-zinc-300 dark:text-zinc-600 mt-0.5">
          #{queue.position}
        </span>
      )}
    </div>
  )
}

export function ProviderList({ providers }) {
  const inSession = providers.filter((p) => p.availability === "busy")
  const available = providers.filter((p) => p.availability === "available")

  if (providers.size === 0) {
    return (
      <div
        className="flex items-center justify-center h-full py-12 text-sm"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        No providers on duty
      </div>
    )
  }

  return (
    <div>
      {inSession.size > 0 && (
        <>
          <SectionHeader label="In session" count={inSession.size} />
          {inSession.toArray().map((p, i) => (
            <ProviderRow key={p.code ?? p.id ?? i} provider={p} />
          ))}
        </>
      )}
      {available.size > 0 && (
        <>
          <SectionHeader label="Available" count={available.size} />
          {available.toArray().map((p, i) => (
            <ProviderRow key={p.code ?? p.id ?? i} provider={p} />
          ))}
        </>
      )}
    </div>
  )
}
```

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=ProvidersPanel/__tests__/ProviderList.test
```

Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/ProvidersPanel/ProviderList.jsx \
        app/frontend/features/Chat/ProvidersPanel/__tests__/ProviderList.test.jsx
git commit -m "✨ Extract ProviderList from ProvidersDropup

Lifts the in-session/available grouped list. Adds empty state. Palette
migrated to theme tokens."
```

---

## Task 15: Create `ProvidersPanel` route handler

**Files:**
- Create: `app/frontend/features/Chat/ProvidersPanel/index.jsx`
- Create: `app/frontend/features/Chat/ProvidersPanel/__tests__/index.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/ProvidersPanel/__tests__/index.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react"
import { useEffect } from "react"
import { List } from "immutable"
import { CareAppProvider, useCareApp } from "../../CareAppContext"
import { ProvidersPanel } from "../index"

function ContextSeeder({ providers, children }) {
  const { setProviders } = useCareApp()
  useEffect(() => { if (providers) setProviders(providers) }, []) // eslint-disable-line react-hooks/exhaustive-deps
  return children
}

function renderPanel(providers) {
  return render(
    <CareAppProvider>
      <ContextSeeder providers={providers}>
        <ProvidersPanel />
      </ContextSeeder>
    </CareAppProvider>,
  )
}

describe("ProvidersPanel", () => {
  it("shows 'Providers' title", () => {
    renderPanel()
    expect(screen.getByText("Providers")).toBeInTheDocument()
  })

  it("shows empty state when no providers", () => {
    renderPanel(new List([]))
    expect(screen.getByText(/no providers on duty/i)).toBeInTheDocument()
  })

  it("renders provider names from context", () => {
    renderPanel(new List([
      { name: "Theo", code: "P1", availability: "available", in_progress_queue: null },
    ]))
    expect(screen.getByText("Theo")).toBeInTheDocument()
  })
})
```

- [ ] **Step 2: Run — verify fail**

```bash
npm test -- --testPathPattern=ProvidersPanel/__tests__/index.test
```

Expected: FAIL.

- [ ] **Step 3: Implement `ProvidersPanel`**

`app/frontend/features/Chat/ProvidersPanel/index.jsx`:

```jsx
import { PanelShell } from "../PanelShell"
import { useCareApp } from "../CareAppContext"
import { ProviderList } from "./ProviderList"

export function ProvidersPanel() {
  const { providers } = useCareApp()
  return (
    <PanelShell title="Providers" count={providers.size > 0 ? providers.size : undefined}>
      <ProviderList providers={providers} />
    </PanelShell>
  )
}
```

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=ProvidersPanel/__tests__/index.test
```

Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/ProvidersPanel/index.jsx \
        app/frontend/features/Chat/ProvidersPanel/__tests__/index.test.jsx
git commit -m "✨ Add ProvidersPanel — aside route handler for /providers

Reads providers from CareAppContext; renders ProviderList inside PanelShell."
```

---

## Task 16: Create `AnalyticsPanel` stub

**Files:**
- Create: `app/frontend/features/Chat/AnalyticsPanel/index.jsx`
- Create: `app/frontend/features/Chat/AnalyticsPanel/__tests__/index.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/AnalyticsPanel/__tests__/index.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react"
import { AnalyticsPanel } from "../index"

describe("AnalyticsPanel", () => {
  it("shows 'Analytics' title in the header", () => {
    render(<AnalyticsPanel />)
    expect(screen.getByText("Analytics")).toBeInTheDocument()
  })

  it("shows the Coming soon message", () => {
    render(<AnalyticsPanel />)
    expect(screen.getByText(/coming soon/i)).toBeInTheDocument()
  })

  it("mentions revenue, queue wait times, and session throughput", () => {
    render(<AnalyticsPanel />)
    expect(screen.getByText(/revenue/i)).toBeInTheDocument()
    expect(screen.getByText(/wait times/i)).toBeInTheDocument()
    expect(screen.getByText(/throughput/i)).toBeInTheDocument()
  })
})
```

- [ ] **Step 2: Run — verify fail**

```bash
npm test -- --testPathPattern=AnalyticsPanel/__tests__/index.test
```

Expected: FAIL.

- [ ] **Step 3: Implement `AnalyticsPanel`**

`app/frontend/features/Chat/AnalyticsPanel/index.jsx`:

```jsx
import { ChartBarIcon } from "@heroicons/react/24/outline"
import { PanelShell } from "../PanelShell"

export function AnalyticsPanel() {
  return (
    <PanelShell title="Analytics">
      <div
        className="flex flex-col items-center justify-center h-full px-6 py-12 text-center"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        <ChartBarIcon className="size-12 mb-3" style={{ color: "var(--cc-panel-header-text)" }} />
        <p className="text-base font-semibold" style={{ color: "var(--cc-panel-header-text)" }}>
          Coming soon
        </p>
        <p className="text-sm mt-2 max-w-xs">
          Revenue, queue wait times, and session throughput are on the roadmap.
        </p>
      </div>
    </PanelShell>
  )
}
```

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=AnalyticsPanel/__tests__/index.test
```

Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/AnalyticsPanel/index.jsx \
        app/frontend/features/Chat/AnalyticsPanel/__tests__/index.test.jsx
git commit -m "✨ Add AnalyticsPanel stub

Placeholder for a future analytics feature. Renders a 'Coming soon' card
inside PanelShell. No data, no selectors."
```

---

## Task 17: Create `RailIcon` component

**Files:**
- Create: `app/frontend/features/Chat/RightRail/RailIcon.jsx`
- Create: `app/frontend/features/Chat/RightRail/__tests__/RailIcon.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/RightRail/__tests__/RailIcon.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react"
import { MemoryRouter, Routes, Route } from "react-router-dom"
import { RailIcon } from "../RailIcon"

function DummyIcon(props) {
  return <svg data-testid="dummy" {...props} />
}

function renderAt(path, { badge = 0 } = {}) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        <Route
          path="*"
          element={
            <RailIcon
              to="/queue"
              label="Queue"
              badge={badge}
              icon={<DummyIcon />}
            />
          }
        />
      </Routes>
    </MemoryRouter>,
  )
}

describe("RailIcon", () => {
  it("renders the icon", () => {
    renderAt("/")
    expect(screen.getByTestId("dummy")).toBeInTheDocument()
  })

  it("has the plain label as aria-label when badge is 0", () => {
    renderAt("/")
    expect(screen.getByRole("link", { name: "Queue" })).toBeInTheDocument()
  })

  it("appends badge count to aria-label when badge > 0", () => {
    renderAt("/", { badge: 3 })
    expect(screen.getByRole("link", { name: /queue, 3/i })).toBeInTheDocument()
  })

  it("renders a visible badge pill when badge > 0", () => {
    renderAt("/", { badge: 5 })
    expect(screen.getByText("5")).toBeInTheDocument()
  })

  it("caps badge display at 99+", () => {
    renderAt("/", { badge: 500 })
    expect(screen.getByText("99+")).toBeInTheDocument()
  })

  it("does not render a badge when count is 0", () => {
    renderAt("/")
    expect(screen.queryByText(/^\d+$/)).not.toBeInTheDocument()
  })

  it("sets aria-current=page when the path matches", () => {
    renderAt("/queue")
    expect(screen.getByRole("link")).toHaveAttribute("aria-current", "page")
  })

  it("does not set aria-current when the path does not match", () => {
    renderAt("/")
    expect(screen.getByRole("link")).not.toHaveAttribute("aria-current")
  })
})
```

- [ ] **Step 2: Run — verify fail**

```bash
npm test -- --testPathPattern=RailIcon.test
```

Expected: FAIL.

- [ ] **Step 3: Implement `RailIcon`**

`app/frontend/features/Chat/RightRail/RailIcon.jsx`:

```jsx
import { NavLink } from "react-router-dom"

export function RailIcon({ to, label, badge = 0, icon }) {
  const displayBadge = badge > 99 ? "99+" : String(badge)
  const ariaLabel = badge > 0 ? `${label}, ${badge}` : label

  return (
    <NavLink
      to={to}
      end
      aria-label={ariaLabel}
      title={label}
      className={({ isActive }) =>
        `relative flex h-16 items-center justify-center transition outline-none ${
          isActive ? "cc-rail-cell--active" : "cc-rail-cell"
        }`
      }
    >
      {({ isActive }) => (
        <>
          {isActive && (
            <span
              aria-hidden="true"
              className="absolute left-0 top-3 bottom-3 w-[3px] rounded-r-full"
              style={{ background: "var(--cc-rail-icon-active)" }}
            />
          )}
          <span
            className="flex size-6 items-center justify-center"
            style={{
              color: isActive
                ? "var(--cc-rail-icon-active)"
                : badge > 0
                  ? "var(--cc-rail-icon)"
                  : "var(--cc-rail-icon-muted)",
            }}
          >
            {icon}
          </span>
          {badge > 0 && (
            <span
              className="absolute top-2 right-2 flex h-5 min-w-5 items-center justify-center rounded-full px-1 text-[10px] font-bold leading-none"
              style={{ background: "var(--cc-badge-bg)", color: "var(--cc-badge-text)" }}
            >
              {displayBadge}
            </span>
          )}
        </>
      )}
    </NavLink>
  )
}
```

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=RailIcon.test
```

Expected: PASS (8 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/RightRail/RailIcon.jsx \
        app/frontend/features/Chat/RightRail/__tests__/RailIcon.test.jsx
git commit -m "✨ Add RailIcon — NavLink + badge + active indicator

Handles active styling (left accent bar + coloured icon), badge pill with
99+ cap, and aria-current=page when the route matches."
```

---

## Task 18: Move `CashRegisterIcon` + `QueueIcon` into `RightRail/`

**Files:**
- Copy: `app/frontend/features/Chat/Box/CashRegisterIcon.jsx` → `app/frontend/features/Chat/RightRail/CashRegisterIcon.jsx`
- Copy: `app/frontend/features/Chat/Box/QueueIcon.jsx` → `app/frontend/features/Chat/RightRail/QueueIcon.jsx`
- Originals stay until the final cleanup task to avoid breaking the existing Toolbar until it's deleted.

- [ ] **Step 1: Copy both files verbatim**

```bash
cp app/frontend/features/Chat/Box/CashRegisterIcon.jsx \
   app/frontend/features/Chat/RightRail/CashRegisterIcon.jsx
cp app/frontend/features/Chat/Box/QueueIcon.jsx \
   app/frontend/features/Chat/RightRail/QueueIcon.jsx
```

- [ ] **Step 2: Run existing tests to confirm both locations work**

```bash
npm test
```

Expected: PASS across the whole suite (copies don't break anything).

- [ ] **Step 3: Commit**

```bash
git add app/frontend/features/Chat/RightRail/CashRegisterIcon.jsx \
        app/frontend/features/Chat/RightRail/QueueIcon.jsx
git commit -m "📦 Copy CashRegisterIcon + QueueIcon into RightRail/

Staging for Toolbar deletion. Both copies are identical to the originals;
originals are removed in the final cleanup task."
```

---

## Task 19: Create `RightRail` component

**Files:**
- Create: `app/frontend/features/Chat/RightRail/index.jsx`
- Create: `app/frontend/features/Chat/RightRail/__tests__/index.test.jsx`

- [ ] **Step 1: Write the failing test**

`app/frontend/features/Chat/RightRail/__tests__/index.test.jsx`:

```jsx
import { act, render, screen, fireEvent } from "@testing-library/react"
import { useEffect } from "react"
import { List } from "immutable"
import { MemoryRouter, Routes, Route, useLocation } from "react-router-dom"
import { CareAppProvider, useCareApp } from "../../CareAppContext"
import { RightRail } from "../index"

function ContextSeeder({ seed, children }) {
  const { setCustomers, setOrders, setProviders } = useCareApp()
  useEffect(() => {
    if (seed?.customers) setCustomers(seed.customers)
    if (seed?.orders)    setOrders(seed.orders)
    if (seed?.providers) setProviders(seed.providers)
  }, []) // eslint-disable-line react-hooks/exhaustive-deps
  return children
}

function LocationProbe() {
  const loc = useLocation()
  return <div data-testid="loc">{loc.pathname}</div>
}

function renderRail({ initialPath = "/", seed } = {}) {
  return render(
    <MemoryRouter initialEntries={[initialPath]}>
      <CareAppProvider>
        <ContextSeeder seed={seed}>
          <Routes>
            <Route path="*" element={<><RightRail /><LocationProbe /></>} />
          </Routes>
        </ContextSeeder>
      </CareAppProvider>
    </MemoryRouter>,
  )
}

const WAITING_CUSTOMERS = new List([
  { id: 1, name: "A", bookings: [{ queue_status: "Upcoming", queue_id: "Q-1" }] },
  { id: 2, name: "B", bookings: [{ queue_status: "In session", queue_id: "Q-2" }] },
])

const CHECKING_OUT = new List([
  { id: 1, status: "checking_out", total: { cents: 100, currency_iso: "PHP" }, customer: { name: "X" } },
])

const PROVIDERS = new List([
  { id: "p1", name: "P1", availability: "available", in_progress_queue: null },
])

describe("RightRail", () => {
  it("renders four rail icons (Queue, Register, Providers, Analytics)", () => {
    renderRail()
    expect(screen.getByRole("link", { name: /queue/i })).toBeInTheDocument()
    expect(screen.getByRole("link", { name: /register/i })).toBeInTheDocument()
    expect(screen.getByRole("link", { name: /providers/i })).toBeInTheDocument()
    expect(screen.getByRole("link", { name: /analytics/i })).toBeInTheDocument()
  })

  it("does not render a close button when route is /", () => {
    renderRail()
    expect(screen.queryByRole("button", { name: /close/i })).not.toBeInTheDocument()
  })

  it("renders a close button when route is /queue", () => {
    renderRail({ initialPath: "/queue" })
    expect(screen.getByRole("button", { name: /close panel/i })).toBeInTheDocument()
  })

  it("shows queue badge when customers have matching bookings", () => {
    renderRail({ seed: { customers: WAITING_CUSTOMERS } })
    const queueLink = screen.getByRole("link", { name: /queue/i })
    expect(queueLink).toHaveTextContent("2")
  })

  it("shows register badge when orders are checking out", () => {
    renderRail({ seed: { orders: CHECKING_OUT } })
    const regLink = screen.getByRole("link", { name: /register/i })
    expect(regLink).toHaveTextContent("1")
  })

  it("shows providers badge", () => {
    renderRail({ seed: { providers: PROVIDERS } })
    const provLink = screen.getByRole("link", { name: /providers/i })
    expect(provLink).toHaveTextContent("1")
  })

  it("never shows an analytics badge", () => {
    renderRail({ seed: { customers: WAITING_CUSTOMERS } })
    const analyticsLink = screen.getByRole("link", { name: /analytics/i })
    expect(analyticsLink).not.toHaveTextContent(/\d/)
  })

  it("navigates to / when the close button is clicked", () => {
    renderRail({ initialPath: "/queue" })
    fireEvent.click(screen.getByRole("button", { name: /close panel/i }))
    expect(screen.getByTestId("loc")).toHaveTextContent("/")
  })

  it("navigates to / when Esc is pressed while aside is open", () => {
    renderRail({ initialPath: "/queue" })
    act(() => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }))
    })
    expect(screen.getByTestId("loc")).toHaveTextContent("/")
  })
})
```

- [ ] **Step 2: Run — verify fail**

```bash
npm test -- --testPathPattern=RightRail/__tests__/index.test
```

Expected: FAIL.

- [ ] **Step 3: Implement `RightRail`**

`app/frontend/features/Chat/RightRail/index.jsx`:

```jsx
import { useEffect, useMemo } from "react"
import { useNavigate, useOutlet } from "react-router-dom"
import { IdentificationIcon, ChartBarIcon, XMarkIcon } from "@heroicons/react/24/solid"
import { useCareApp, filterCustomersByBookings, filterOrdersByStatus } from "../CareAppContext"
import { RailIcon } from "./RailIcon"
import { CashRegisterIcon } from "./CashRegisterIcon"
import { QueueIcon } from "./QueueIcon"

export function RightRail() {
  const outlet = useOutlet()
  const navigate = useNavigate()
  const { customers, orders, providers } = useCareApp()

  const queueCount = useMemo(
    () => filterCustomersByBookings(customers, ["Upcoming", "In session"], (b) => b).size,
    [customers],
  )
  const registerCount = useMemo(
    () => filterOrdersByStatus(orders, "checking_out").size,
    [orders],
  )

  useEffect(() => {
    if (!outlet) return
    function handleKey(e) {
      if (e.key === "Escape") navigate("/")
    }
    document.addEventListener("keydown", handleKey)
    return () => document.removeEventListener("keydown", handleKey)
  }, [outlet, navigate])

  return (
    <nav
      className="sticky top-0 flex h-screen w-14 flex-col border-l"
      style={{
        background: "var(--cc-rail-bg)",
        borderColor: "var(--cc-rail-border)",
      }}
      aria-label="Chat navigation"
    >
      <RailIcon to="/queue"     label="Queue"     badge={queueCount}    icon={<QueueIcon className="size-6" />} />
      <RailIcon to="/register"  label="Register"  badge={registerCount} icon={<CashRegisterIcon className="size-6" />} />
      <RailIcon to="/providers" label="Providers" badge={providers.size} icon={<IdentificationIcon className="size-6" />} />
      <RailIcon to="/analytics" label="Analytics" badge={0}             icon={<ChartBarIcon className="size-6" />} />

      <div className="flex-1" />

      {outlet && (
        <>
          <div
            className="mx-3 my-2 h-px"
            style={{ background: "var(--cc-rail-border)" }}
            aria-hidden="true"
          />
          <button
            type="button"
            aria-label="Close panel"
            title="Close panel"
            onClick={() => navigate("/")}
            className="flex h-16 items-center justify-center transition"
            style={{ color: "var(--cc-rail-icon-muted)" }}
            onMouseEnter={(e) => (e.currentTarget.style.color = "var(--cc-rail-icon-hover)")}
            onMouseLeave={(e) => (e.currentTarget.style.color = "var(--cc-rail-icon-muted)")}
          >
            <XMarkIcon className="size-6" />
          </button>
        </>
      )}
    </nav>
  )
}
```

- [ ] **Step 4: Run — verify PASS**

```bash
npm test -- --testPathPattern=RightRail/__tests__/index.test
```

Expected: PASS (9 tests).

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/RightRail/index.jsx \
        app/frontend/features/Chat/RightRail/__tests__/index.test.jsx
git commit -m "✨ Add RightRail — persistent rail with routed panels

4 NavLinks (Queue/Register/Providers/Analytics) + conditional close button
at the bottom. Badge counts read from CareAppContext. Esc navigates home
when the aside is open."
```

---

## Task 20: Wire routes in `App.tsx` and update `ChatPage`

**Files:**
- Modify: `app/frontend/App.tsx`
- Modify: `app/frontend/pages/ChatPage.tsx`

- [ ] **Step 1: Add rail-destination routes in `App.tsx`**

Add imports near the existing feature imports:

```tsx
import { QueuePanel } from "@/features/Chat/QueuePanel";
import { OrdersPanel } from "@/features/Chat/OrdersPanel";
import { ProvidersPanel } from "@/features/Chat/ProvidersPanel";
import { AnalyticsPanel } from "@/features/Chat/AnalyticsPanel";
```

In the `<Routes>` block, inside the `<Route path="/" element={<ChatPage />}>` nesting, add four sibling routes alongside the existing `checkout` and `invoice` routes:

```tsx
<Route path="/" element={<ChatPage />}>
  <Route path="queue"     element={<QueuePanel />} />
  <Route path="register"  element={<OrdersPanel />} />
  <Route path="providers" element={<ProvidersPanel />} />
  <Route path="analytics" element={<AnalyticsPanel />} />

  {/* existing — unchanged */}
  <Route path="checkout/:orderIds" element={<OrderCheckoutPanel />} />
  <Route path="checkout/:orderIds/payment" element={<OrderPaymentPanel />} />
  <Route path="invoice/:invoiceId" element={<InvoicePanel />} />
</Route>
```

- [ ] **Step 2: Update `ChatPage.tsx` to mount the rail + responsive aside**

Replace the file contents with:

```tsx
import { Outlet, useOutlet } from "react-router-dom";
import { Chat } from "@/features/Chat";
import { RightRail } from "@/features/Chat/RightRail";

export function ChatPage() {
  const outlet = useOutlet();

  return (
    <article className="flex h-full flex-col">
      <div className="flex flex-auto min-h-0">
        <div className="prose dark:prose-invert mx-auto w-full max-w-5xl flex-auto min-w-0 print:hidden">
          <Chat />
        </div>

        {outlet && (
          <aside
            className="flex flex-col p-4
                       xl:w-[360px] xl:flex-shrink-0 xl:sticky xl:top-0 xl:self-start xl:h-[calc(90vh-1rem)]
                       max-xl:absolute max-xl:inset-y-0 max-xl:right-14 max-xl:left-0 max-xl:z-10"
            style={{ background: "var(--cc-panel-bg)" }}
          >
            <Outlet />
          </aside>
        )}

        <RightRail />
      </div>
    </article>
  );
}
```

- [ ] **Step 3: Run the full test suite**

```bash
npm test
```

Expected: PASS across everything except any dropup-only tests (they continue to pass because their source files still exist). If any test fails, investigate and fix before moving on.

- [ ] **Step 4: Run dev server + manual smoke check**

```bash
bin/dev
```

In another terminal, open http://localhost:3000/app. Verify:

1. Rail is visible on the right.
2. Clicking Queue navigates to `/app/queue`, aside appears with Queue panel, rail close (×) appears at rail bottom.
3. Clicking the rail's Queue icon again navigates to `/app/` and aside closes.
4. Clicking Register → Register panel opens. Selecting an order + Checkout navigates to `/app/checkout/:ids` and aside shows `OrderCheckoutPanel` (existing flow unchanged).
5. Clicking Analytics → "Coming soon" stub renders.
6. Resize window to ~1100px wide — aside goes full-screen over the chat area, rail stays on the right.
7. Press Esc while aside is open → aside closes.
8. Type in the chat input, hold the send button for 1 second → message sends. Release early → nothing sends.
9. Hold the clear (×) inside the input for 1 second → input clears.

If anything is off, pause and diagnose before committing.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/App.tsx app/frontend/pages/ChatPage.tsx
git commit -m "✨ Wire rail routes + mount RightRail on ChatPage

Adds /queue, /register, /providers, /analytics as sibling routes to the
existing /checkout and /invoice. ChatPage gains <RightRail/> and a
responsive aside (side-by-side ≥1280px, fullscreen <1280px)."
```

---

## Task 21: Integration test for ChatPage + rail + routes

**Files:**
- Create: `app/frontend/features/Chat/__tests__/ChatPage.integration.test.jsx`

Note: test-only — no new production code. Named with `.integration.` prefix so it's easy to pick out.

- [ ] **Step 1: Write the integration test**

`app/frontend/features/Chat/__tests__/ChatPage.integration.test.jsx`:

```jsx
import { act, render, screen, fireEvent } from "@testing-library/react"
import { MemoryRouter, Routes, Route } from "react-router-dom"
import { CareAppProvider } from "../CareAppContext"
import { ChatPage } from "@/pages/ChatPage"
import { QueuePanel } from "../QueuePanel"
import { OrdersPanel } from "../OrdersPanel"
import { ProvidersPanel } from "../ProvidersPanel"
import { AnalyticsPanel } from "../AnalyticsPanel"

jest.mock("@/features/Chat", () => ({
  Chat: () => <div data-testid="chat">chat</div>,
}))

function renderAt(initialPath) {
  return render(
    <MemoryRouter initialEntries={[initialPath]}>
      <CareAppProvider>
        <Routes>
          <Route path="/" element={<ChatPage />}>
            <Route path="queue" element={<QueuePanel />} />
            <Route path="register" element={<OrdersPanel />} />
            <Route path="providers" element={<ProvidersPanel />} />
            <Route path="analytics" element={<AnalyticsPanel />} />
          </Route>
        </Routes>
      </CareAppProvider>
    </MemoryRouter>,
  )
}

describe("ChatPage integration with RightRail", () => {
  it("renders Chat and rail on /", () => {
    renderAt("/")
    expect(screen.getByTestId("chat")).toBeInTheDocument()
    expect(screen.getByRole("navigation", { name: /chat navigation/i })).toBeInTheDocument()
  })

  it("shows QueuePanel in the aside when path is /queue", () => {
    renderAt("/queue")
    expect(screen.getByText("Queue")).toBeInTheDocument()
  })

  it("swaps aside content when clicking a different rail icon", () => {
    renderAt("/queue")
    expect(screen.getByText("Queue")).toBeInTheDocument()

    fireEvent.click(screen.getByRole("link", { name: /providers/i }))

    expect(screen.getByText("Providers")).toBeInTheDocument()
    expect(screen.queryByText(/^Queue$/)).not.toBeInTheDocument()
  })

  it("closes aside when clicking the active rail icon again", () => {
    renderAt("/providers")
    fireEvent.click(screen.getByRole("link", { name: /providers/i }))
    // After clicking active link, NavLink with `end` prop navigates to same path,
    // which keeps the route active. Use the close button instead:
    fireEvent.click(screen.getByRole("button", { name: /close panel/i }))
    expect(screen.queryByText(/^Providers$/)).not.toBeInTheDocument()
  })

  it("closes aside on Esc key", () => {
    renderAt("/queue")
    act(() => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }))
    })
    expect(screen.queryByText(/^Queue$/)).not.toBeInTheDocument()
  })
})
```

- [ ] **Step 2: Run — verify PASS**

```bash
npm test -- --testPathPattern=ChatPage.integration.test
```

Expected: PASS (5 tests).

- [ ] **Step 3: Commit**

```bash
git add app/frontend/features/Chat/__tests__/ChatPage.integration.test.jsx
git commit -m "🧪 Add ChatPage + RightRail integration test

Verifies rail navigation, aside swap-on-click, Esc-to-close, and route
→ panel mapping end-to-end."
```

---

## Task 22: Final cleanup — delete old Toolbar, dropups, and moved icons

**Files:**
- Delete: `app/frontend/features/Chat/Box/Toolbar.jsx`
- Delete: `app/frontend/features/Chat/Box/QueuedCustomersDropup.jsx`
- Delete: `app/frontend/features/Chat/Box/CheckingOutOrdersDropup.jsx`
- Delete: `app/frontend/features/Chat/Box/ProvidersDropup.jsx`
- Delete: `app/frontend/features/Chat/Box/FocusTrackerPlugin.jsx`
- Delete: `app/frontend/features/Chat/Box/CashRegisterIcon.jsx` (moved to `RightRail/`)
- Delete: `app/frontend/features/Chat/Box/QueueIcon.jsx` (moved to `RightRail/`)
- Delete: `app/frontend/features/Chat/Box/__tests__/QueuedCustomersDropup.test.jsx`
- Delete: `app/frontend/features/Chat/Box/__tests__/CheckingOutOrdersDropup.test.jsx`
- Delete: `app/frontend/features/Chat/Box/__tests__/ProvidersDropup.test.jsx`

- [ ] **Step 1: Verify nothing else references these files**

```bash
grep -RE "Toolbar|QueuedCustomersDropup|CheckingOutOrdersDropup|ProvidersDropup|FocusTrackerPlugin" app/frontend
```

Expected: only references from the files being deleted (self-references) and possibly imports in the dropup files for each other. No imports from `Box/index.jsx`, `Chat/index.jsx`, etc.

Also check that `Box/CashRegisterIcon.jsx` / `Box/QueueIcon.jsx` imports have no consumers outside their own files:

```bash
grep -RE "from \".*Box/CashRegisterIcon\"|from \".*Box/QueueIcon\"" app/frontend
```

Expected: empty output (the Toolbar was the only consumer and is being deleted).

If unexpected references appear, do NOT delete. Fix them first and restart the step.

- [ ] **Step 2: Delete the files**

```bash
rm app/frontend/features/Chat/Box/Toolbar.jsx
rm app/frontend/features/Chat/Box/QueuedCustomersDropup.jsx
rm app/frontend/features/Chat/Box/CheckingOutOrdersDropup.jsx
rm app/frontend/features/Chat/Box/ProvidersDropup.jsx
rm app/frontend/features/Chat/Box/FocusTrackerPlugin.jsx
rm app/frontend/features/Chat/Box/CashRegisterIcon.jsx
rm app/frontend/features/Chat/Box/QueueIcon.jsx
rm app/frontend/features/Chat/Box/__tests__/QueuedCustomersDropup.test.jsx
rm app/frontend/features/Chat/Box/__tests__/CheckingOutOrdersDropup.test.jsx
rm app/frontend/features/Chat/Box/__tests__/ProvidersDropup.test.jsx
```

- [ ] **Step 3: Run the full test suite**

```bash
npm test
```

Expected: PASS. Full suite. If anything fails, a stray import still references a deleted file — fix that import.

- [ ] **Step 4: Run lints**

```bash
npm run lint:js -- --fix
npm run lint:css
```

Expected: clean. Fix any offences.

- [ ] **Step 5: Manual smoke check (dev server)**

```bash
bin/dev
```

Open http://localhost:3000/app. Verify every interaction from Task 20 Step 4 still works. In particular confirm the input pill's colour under dark-mode toggle matches today's appearance (zinc-800 bg, zinc-700 border, teal focus border).

- [ ] **Step 6: Commit**

```bash
git add -A
git commit -m "🔥 Delete Toolbar, dropups, FocusTrackerPlugin, moved icons

The right rail is now the sole navigation surface and ClearButton lives in
the input. Removing the superseded files and their tests — panel-based
replacements cover the same behaviour."
```

---

## Self-Review

Running the checks in writing-plans skill §Self-Review:

**1. Spec coverage.** Each spec section maps to a task:

| Spec § | Task(s) |
|---|---|
| §3 Architecture (file map, routes, data flow, ChatPage layout, responsive) | 20 |
| §4 RightRail component | 17 (RailIcon), 19 (RightRail) |
| §5.1 PanelShell | 9 |
| §5.2 QueuePanel | 10, 11 |
| §5.3 OrdersPanel | 12, 13 |
| §5.4 ProvidersPanel | 14, 15 |
| §5.5 AnalyticsPanel | 16 |
| §6.1 Deletions | 22 |
| §6.2 Inline ClearButton | 6 |
| §6.3 SendButton modified | 7 |
| §6.4 useHoldGesture | 3 |
| §6.5 HoldProgressBar + HoldStateContext | 4, 5 |
| §6.8 Input-pill tokenisation | 1, 8 |
| §7 Theme tokens | 1 |
| §8 Interaction specs | 3, 6, 7, 17, 19 |
| §9 Testing strategy | 3, 5, 6, 7, 8, 9, 10-16, 17, 19, 21 |

Plus the `useEditorHasText` extraction (Task 2) — needed because Toolbar is deleted. Plus the icon-copy step (Task 18) — pragmatic sequencing.

**2. Placeholder scan.** No "TBD", "implement later", or "similar to task N" — all tasks ship full code. The self-reviewed spec already had Analytics marked as a stub with exact copy.

**3. Type consistency.**
- `useHoldGesture` return shape: `{ progress, action, isActive, handlers: { onPointerDown, onPointerUp, onPointerLeave, onPointerCancel } }` — matches in Task 3 (impl) and Tasks 6 + 7 (consumers).
- `HoldStateContext` value shape: `{ active: 'idle'|'submit'|'clear', progress: 0..1, setHoldState }` — matches in Tasks 4, 5, 6, 7.
- `PanelShell` props: `{ title, count?, footer?, children }` — matches in Tasks 9, 11, 13, 15, 16.
- `RailIcon` props: `{ to, label, badge, icon }` — matches in Tasks 17, 19.
- `OrderList` emits `onCheckout(Set<id>)`; `OrdersPanel` consumes it as `ids => navigate('/checkout/...')` — consistent in Tasks 12, 13.

**4. Test coverage.** Every new/modified file has a matching `__tests__/` file except: `HoldStateContext.jsx` (tiny provider — exercised transitively by HoldProgressBar/ClearButton/SendButton tests) and the icon copies in Task 18 (they're byte-identical to the originals that already have coverage through Toolbar tests — and those tests vanish in Task 22 as part of the Toolbar removal).

**5. Commit cadence.** 22 tasks = 22 commits. Each leaves the tree in a working state (tests green, app boots). The only step that could regress dev-server rendering is Task 20 (route wiring) — but it ships after all panels and the rail already pass their own tests.

Plan is ready.

---

## Execution Handoff

**Plan complete and saved to `docs/superpowers/plans/2026-04-20-chat-right-rail.md`. Two execution options:**

1. **Subagent-Driven (recommended)** — a fresh subagent handles each task, with two-stage review between tasks. Fast iteration, keeps main context focused.
2. **Inline Execution** — execute tasks in this session using `superpowers:executing-plans`, batched with checkpoints for review.

**Which approach?**
