# ChatBox Visual Refresh Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the ChatBox composer chip-based queued lines, a device-appropriate send gesture (instant click on desktop, 500ms hold on touch, down from 1000ms), and an always-visible disconnected-state banner, per `docs/superpowers/specs/2026-07-12-chatbox-visual-refresh-design.md`.

**Architecture:** "Committed" lines move out of the Lexical editor into plain React state (`committedLines: string[]`) owned by `ChatBox` and threaded down to `Pill`'s children and `SuggestionCards`. A new `CommitLinePlugin` intercepts `Shift+Enter` to push the active line into that state instead of inserting a raw `LineBreakNode`; a new `QueuedChips` component renders it as removable chips. `SubmitPlugin`/`SendButton` join `committedLines` + the active line on submit. The shared Jest Lexical mock is upgraded first, since it currently only supports one registered handler per command name — insufficient once `CommitLinePlugin` and `SubmitPlugin` both register `KEY_ENTER_COMMAND` in the same tree.

**Tech Stack:** React, Lexical (`lexical`, `@lexical/react`), Jest + React Testing Library, Tailwind.

## Global Constraints

- Desktop (`!isTouch`): Send button click fires immediately — no hold, no progress bar.
- Touch (`isTouch`): Send button and the empty-suggestion-card send shortcut require a 500ms hold (down from 1000ms).
- Hold-to-clear stays exactly 3000ms, on every device — unchanged duration, only what it resets grows (also resets `committedLines`).
- `DisconnectedBanner` renders on any device when `!cableConnected` (currently touch-only).
- Suggestion cards stay always-visible (dead commented-out visibility gate deleted, behavior unchanged).
- No new design tokens; reuse existing `--cc-*` custom properties.
- Pasted multi-line text is **not** auto-split into chips (out of scope — see design doc).
- Backspace does **not** pop a chip back into the editor — removal is only via the chip's own "✕" (out of scope).

---

### Task 1: Upgrade the shared Lexical mock to support multi-handler command dispatch

**Problem:** `jest/__mocks__/lexical-react/LexicalComposerContext.cjs`'s `registeredCommands` is a `Map<name, singleHandler>` — a second `registerCommand` call for the same command name silently overwrites the first. Real Lexical dispatches to *all* registered handlers for a command, in descending priority order, stopping at the first one that returns `true`. Task 2 (`CommitLinePlugin`) adds a second unconditional `KEY_ENTER_COMMAND` registration alongside `SubmitPlugin`'s existing one — the naive mock cannot support both existing in the same render tree at once.

**Files:**
- Modify: `jest/__mocks__/lexical-react/LexicalComposerContext.cjs`
- Test: `app/frontend/features/Chat/Box/__tests__/lexicalCommandMock.test.js`

**Interfaces:**
- Produces: `mockEditor.registerCommand(command, handler, priority)` — now accepts and honors `priority` (a number; higher runs first, matching `COMMAND_PRIORITY_CRITICAL(4) > HIGH(3) > NORMAL(2) > LOW(1) > EDITOR(0)` from `jest/__mocks__/lexical.cjs`). `mockEditor.registeredCommands.get(name)` still returns a single invocable function (a dispatcher over all handlers for that name), preserving every existing call site (`index.test.jsx`, etc.). `mockEditor.registeredCommands.has(name)` / `.clear()` behave the same as before.

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Chat/Box/__tests__/lexicalCommandMock.test.js`:

```js
import { mockEditor } from "@lexical/react/LexicalComposerContext";

describe("shared Lexical mock — multi-handler command dispatch", () => {
  beforeEach(() => {
    mockEditor.registeredCommands.clear();
  });

  it("dispatches to handlers in descending priority order", () => {
    const calls = [];
    mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("low"); return false; }, 1);
    mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("high"); return false; }, 3);

    const dispatch = mockEditor.registeredCommands.get("TEST_COMMAND");
    const result = dispatch({});

    expect(calls).toEqual(["high", "low"]);
    expect(result).toBe(false);
  });

  it("stops calling further handlers once one returns true", () => {
    const calls = [];
    mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("high"); return true; }, 3);
    mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("low"); return false; }, 1);

    const dispatch = mockEditor.registeredCommands.get("TEST_COMMAND");
    const result = dispatch({});

    expect(calls).toEqual(["high"]);
    expect(result).toBe(true);
  });

  it("removes only its own handler when unregistered, leaving others intact", () => {
    const calls = [];
    const unregisterA = mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("a"); return false; }, 2);
    mockEditor.registerCommand("TEST_COMMAND", () => { calls.push("b"); return false; }, 1);

    unregisterA();

    const dispatch = mockEditor.registeredCommands.get("TEST_COMMAND");
    dispatch({});

    expect(calls).toEqual(["b"]);
  });

  it("deletes the map entry entirely once the last handler for a command unregisters", () => {
    const unregister = mockEditor.registerCommand("TEST_COMMAND", () => true, 0);
    expect(mockEditor.registeredCommands.has("TEST_COMMAND")).toBe(true);

    unregister();

    expect(mockEditor.registeredCommands.has("TEST_COMMAND")).toBe(false);
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/lexicalCommandMock.test.js`
Expected: FAIL — `calls` will be e.g. `["low"]` only (second registration overwrote the first), not `["high", "low"]`.

- [ ] **Step 3: Rewrite the mock**

Replace the full contents of `jest/__mocks__/lexical-react/LexicalComposerContext.cjs`:

```js
const handlersByName = new Map()
const registeredCommands = new Map()
const updateListeners = []
let nextHandlerId = 0

function buildDispatcher(name) {
  return (payload) => {
    const entries = handlersByName.get(name) || []
    const sorted = [...entries].sort((a, b) => b.priority - a.priority)
    for (const entry of sorted) {
      if (entry.handler(payload) === true) return true
    }
    return false
  }
}

function syncDispatcher(name) {
  const entries = handlersByName.get(name)
  if (!entries || entries.length === 0) {
    registeredCommands.delete(name)
  } else {
    registeredCommands.set(name, buildDispatcher(name))
  }
}

const nativeClear = registeredCommands.clear.bind(registeredCommands)
registeredCommands.clear = () => {
  handlersByName.clear()
  nativeClear()
}

const mockEditor = {
  update: jest.fn((fn) => fn()),
  focus: jest.fn(),
  setEditable: jest.fn(),
  getRootElement: jest.fn(() => ({ blur: jest.fn() })),
  registerCommand: jest.fn((command, handler, priority) => {
    const name = command?.toString?.() || command
    const id = nextHandlerId++
    const entries = handlersByName.get(name) || []
    entries.push({ id, handler, priority: typeof priority === "number" ? priority : 0 })
    handlersByName.set(name, entries)
    syncDispatcher(name)
    return () => {
      const remaining = (handlersByName.get(name) || []).filter((e) => e.id !== id)
      handlersByName.set(name, remaining)
      syncDispatcher(name)
    }
  }),
  registerUpdateListener: jest.fn((listener) => {
    updateListeners.push(listener)
    return () => {
      const idx = updateListeners.indexOf(listener)
      if (idx >= 0) updateListeners.splice(idx, 1)
    }
  }),
  registeredCommands,
  updateListeners,
}

module.exports = {
  useLexicalComposerContext: jest.fn(() => [mockEditor]),
  mockEditor,
}
```

- [ ] **Step 4: Run the new test to verify it passes**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/lexicalCommandMock.test.js`
Expected: PASS (4 tests)

- [ ] **Step 5: Run the full existing Box test suite to confirm no regression**

Run: `npx jest app/frontend/features/Chat/Box`
Expected: PASS — all existing suites (`index.test.jsx`, `SendButton.test.jsx`, `ClearButton.test.jsx`, `SuggestionCards.test.jsx`, etc.) still pass. These already rely on `mockEditor.registeredCommands.get("KEY_ENTER_COMMAND")` behaving as a single invocable handler; the new dispatcher preserves that shape while fixing the underlying multi-handler bug.

- [ ] **Step 6: Commit**

```bash
git add jest/__mocks__/lexical-react/LexicalComposerContext.cjs app/frontend/features/Chat/Box/__tests__/lexicalCommandMock.test.js
git commit -m "test: support multiple priority-ordered handlers per Lexical command in the shared mock"
```

---

### Task 2: `CommitLinePlugin` — Shift+Enter commits the active line

**Files:**
- Create: `app/frontend/features/Chat/Box/CommitLinePlugin.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/CommitLinePlugin.test.jsx`

**Interfaces:**
- Consumes: nothing beyond `useLexicalComposerContext()` (mocked in tests via `@lexical/react/LexicalComposerContext`'s `mockEditor`)
- Produces: `<CommitLinePlugin onCommitLine={(text: string) => void} />` — a Lexical plugin (renders `null`) that registers `KEY_ENTER_COMMAND` at `COMMAND_PRIORITY_HIGH` (value `3`), same tier as `SubmitPlugin`. On `Shift+Enter` with non-empty active-line text: calls `onCommitLine(text)`, clears the editor to a single empty paragraph, `preventDefault()`s, returns `true`. On `Shift+Enter` with empty text: `preventDefault()`s, returns `true`, no-op (no commit, no raw line break). On plain `Enter` (no shiftKey): returns `false` (falls through to `SubmitPlugin`).

- [ ] **Step 1: Write the failing tests**

Create `app/frontend/features/Chat/Box/__tests__/CommitLinePlugin.test.jsx`:

```jsx
import { act, render } from "@testing-library/react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { CommitLinePlugin } from "../CommitLinePlugin";

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => text),
    clear: jest.fn(),
    append: jest.fn(),
  });
}

function pressEnter(eventProps = {}) {
  const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
  let result;
  act(() => {
    result = handler({ preventDefault: jest.fn(), ...eventProps });
  });
  return result;
}

describe("CommitLinePlugin", () => {
  beforeEach(() => {
    mockEditor.registeredCommands.clear();
    jest.clearAllMocks();
  });

  it("commits the active line's text on Shift+Enter", () => {
    const onCommitLine = jest.fn();
    seedText("show customers");
    render(<CommitLinePlugin onCommitLine={onCommitLine} />);

    pressEnter({ shiftKey: true });

    expect(onCommitLine).toHaveBeenCalledWith("show customers");
  });

  it("clears the editor after committing", () => {
    const { $getRoot } = require("lexical");
    seedText("show customers");
    render(<CommitLinePlugin onCommitLine={jest.fn()} />);

    pressEnter({ shiftKey: true });

    expect($getRoot().clear).toHaveBeenCalled();
    expect($getRoot().append).toHaveBeenCalled();
  });

  it("does not commit on Shift+Enter when the active line is empty", () => {
    const onCommitLine = jest.fn();
    seedText("   ");
    render(<CommitLinePlugin onCommitLine={onCommitLine} />);

    const result = pressEnter({ shiftKey: true });

    expect(onCommitLine).not.toHaveBeenCalled();
    expect(result).toBe(true);
  });

  it("does not intercept plain Enter — falls through", () => {
    const onCommitLine = jest.fn();
    seedText("show customers");
    render(<CommitLinePlugin onCommitLine={onCommitLine} />);

    const result = pressEnter({ shiftKey: false });

    expect(onCommitLine).not.toHaveBeenCalled();
    expect(result).toBe(false);
  });
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/CommitLinePlugin.test.jsx`
Expected: FAIL with "Cannot find module '../CommitLinePlugin'"

- [ ] **Step 3: Write the implementation**

Create `app/frontend/features/Chat/Box/CommitLinePlugin.jsx`:

```jsx
import { useCallback, useEffect } from "react";
import {
  $getRoot,
  $createParagraphNode,
  COMMAND_PRIORITY_HIGH,
  KEY_ENTER_COMMAND,
} from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";

export function CommitLinePlugin({ onCommitLine }) {
  const [editor] = useLexicalComposerContext();

  const handleShiftEnter = useCallback(() => {
    editor.update(() => {
      const text = $getRoot().getTextContent().trim();
      if (!text) return;
      onCommitLine(text);
      $getRoot().clear();
      $getRoot().append($createParagraphNode());
    });
  }, [editor, onCommitLine]);

  useEffect(() => {
    return editor.registerCommand(
      KEY_ENTER_COMMAND,
      (event) => {
        if (!event?.shiftKey) return false;
        event?.preventDefault();
        handleShiftEnter();
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );
  }, [editor, handleShiftEnter]);

  return null;
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/CommitLinePlugin.test.jsx`
Expected: PASS (4 tests)

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/CommitLinePlugin.jsx app/frontend/features/Chat/Box/__tests__/CommitLinePlugin.test.jsx
git commit -m "feat: add CommitLinePlugin — Shift+Enter commits the active line"
```

---

### Task 3: `QueuedChips` — presentational chip list

**Files:**
- Create: `app/frontend/features/Chat/Box/QueuedChips.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/QueuedChips.test.jsx`

**Interfaces:**
- Produces: `<QueuedChips lines={string[]} onRemove={(index: number) => void} />` — pure presentational component, no Lexical/context coupling. Renders `null` when `lines` is empty. Renders one chip per entry, each with the 1-based index label and a "✕" button that calls `onRemove(index)` with the 0-based index.

- [ ] **Step 1: Write the failing tests**

Create `app/frontend/features/Chat/Box/__tests__/QueuedChips.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { QueuedChips } from "../QueuedChips";

describe("QueuedChips", () => {
  it("renders nothing when there are no lines", () => {
    const { container } = render(<QueuedChips lines={[]} onRemove={jest.fn()} />);
    expect(container).toBeEmptyDOMElement();
  });

  it("renders one chip per line", () => {
    render(
      <QueuedChips
        lines={["start new customer jerry", "attendance: Alice is late"]}
        onRemove={jest.fn()}
      />,
    );
    expect(screen.getByText("start new customer jerry")).toBeInTheDocument();
    expect(screen.getByText("attendance: Alice is late")).toBeInTheDocument();
  });

  it("calls onRemove with the entry's index when its remove button is clicked", async () => {
    const onRemove = jest.fn();
    const user = userEvent.setup();
    render(
      <QueuedChips
        lines={["line one", "line two"]}
        onRemove={onRemove}
      />,
    );

    await user.click(screen.getByRole("button", { name: /remove queued line 2/i }));

    expect(onRemove).toHaveBeenCalledWith(1);
  });
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/QueuedChips.test.jsx`
Expected: FAIL with "Cannot find module '../QueuedChips'"

- [ ] **Step 3: Write the implementation**

Create `app/frontend/features/Chat/Box/QueuedChips.jsx`:

```jsx
export function QueuedChips({ lines, onRemove }) {
  if (!lines.length) return null;

  return (
    <div className="mb-1.5 flex flex-col gap-1">
      {lines.map((line, index) => (
        <div
          key={index}
          className="flex items-center gap-2 rounded-lg bg-black/5 px-2.5 py-1.5 text-sm dark:bg-white/5"
          style={{ color: "var(--cc-input-text)" }}
        >
          <span className="flex size-4 shrink-0 items-center justify-center rounded-full bg-black/10 text-[9px] text-zinc-500 dark:bg-white/10 dark:text-zinc-400">
            {index + 1}
          </span>
          <span className="min-w-0 flex-1 truncate">{line}</span>
          <button
            type="button"
            aria-label={`Remove queued line ${index + 1}`}
            onClick={() => onRemove(index)}
            className="shrink-0 text-zinc-400 transition hover:text-[var(--cc-danger)]"
          >
            ✕
          </button>
        </div>
      ))}
    </div>
  );
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/QueuedChips.test.jsx`
Expected: PASS (3 tests)

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/QueuedChips.jsx app/frontend/features/Chat/Box/__tests__/QueuedChips.test.jsx
git commit -m "feat: add QueuedChips — removable chip list for queued lines"
```

---

### Task 4: `SubmitPlugin` builds the final text from `committedLines` + the active line

**Files:**
- Modify: `app/frontend/features/Chat/Box/SubmitPlugin.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/SubmitPlugin.test.jsx` (new — this plugin had no dedicated test file before; it was only exercised indirectly through `index.test.jsx`)

**Interfaces:**
- Consumes: nothing new
- Produces: `<SubmitPlugin onSubmit={(text: string) => void} committedLines={string[]} onSubmitted={() => void} />`. On plain `Enter`: builds `lines = activeText.trim() ? [...committedLines, activeText.trim()] : committedLines`; if `lines.length === 0`, no-op; otherwise clears the editor, calls `onSubmit(lines.join("\n"))`, then `onSubmitted()`.

- [ ] **Step 1: Write the failing tests**

Create `app/frontend/features/Chat/Box/__tests__/SubmitPlugin.test.jsx`:

```jsx
import { act, render } from "@testing-library/react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { SubmitPlugin } from "../SubmitPlugin";

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => text),
    clear: jest.fn(),
    append: jest.fn(),
  });
}

function pressEnter(eventProps = {}) {
  const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
  let result;
  act(() => {
    result = handler({ preventDefault: jest.fn(), ...eventProps });
  });
  return result;
}

describe("SubmitPlugin", () => {
  beforeEach(() => {
    mockEditor.registeredCommands.clear();
    jest.clearAllMocks();
  });

  it("submits only the active line when there are no committed lines", () => {
    const onSubmit = jest.fn();
    seedText("show customers");
    render(<SubmitPlugin onSubmit={onSubmit} committedLines={[]} onSubmitted={jest.fn()} />);

    pressEnter();

    expect(onSubmit).toHaveBeenCalledWith("show customers");
  });

  it("joins committed lines with the active line on submit", () => {
    const onSubmit = jest.fn();
    seedText("show customers");
    render(
      <SubmitPlugin
        onSubmit={onSubmit}
        committedLines={["start new customer jerry", "attendance: Alice is late"]}
        onSubmitted={jest.fn()}
      />,
    );

    pressEnter();

    expect(onSubmit).toHaveBeenCalledWith(
      "start new customer jerry\nattendance: Alice is late\nshow customers",
    );
  });

  it("submits committed lines alone when the active line is empty", () => {
    const onSubmit = jest.fn();
    seedText("");
    render(
      <SubmitPlugin
        onSubmit={onSubmit}
        committedLines={["show customers"]}
        onSubmitted={jest.fn()}
      />,
    );

    pressEnter();

    expect(onSubmit).toHaveBeenCalledWith("show customers");
  });

  it("does not submit when both committed lines and the active line are empty", () => {
    const onSubmit = jest.fn();
    seedText("");
    render(<SubmitPlugin onSubmit={onSubmit} committedLines={[]} onSubmitted={jest.fn()} />);

    pressEnter();

    expect(onSubmit).not.toHaveBeenCalled();
  });

  it("calls onSubmitted after a successful submit", () => {
    const onSubmitted = jest.fn();
    seedText("hi");
    render(<SubmitPlugin onSubmit={jest.fn()} committedLines={[]} onSubmitted={onSubmitted} />);

    pressEnter();

    expect(onSubmitted).toHaveBeenCalled();
  });

  it("does not submit on Shift+Enter", () => {
    const onSubmit = jest.fn();
    seedText("hello");
    render(<SubmitPlugin onSubmit={onSubmit} committedLines={[]} onSubmitted={jest.fn()} />);

    const result = pressEnter({ shiftKey: true });

    expect(onSubmit).not.toHaveBeenCalled();
    expect(result).toBe(false);
  });
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/SubmitPlugin.test.jsx`
Expected: FAIL — `committedLines` prop not yet consumed; joined-text assertions fail.

- [ ] **Step 3: Update the implementation**

Replace the contents of `app/frontend/features/Chat/Box/SubmitPlugin.jsx`:

```jsx
import { useCallback, useEffect } from "react";
import {
  $getRoot,
  $createParagraphNode,
  COMMAND_PRIORITY_HIGH,
  KEY_ENTER_COMMAND,
} from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";

export function SubmitPlugin({ onSubmit, committedLines = [], onSubmitted = () => {} }) {
  const [editor] = useLexicalComposerContext();

  const handleSubmit = useCallback(() => {
    editor.update(() => {
      const activeText = $getRoot().getTextContent().trim();
      const lines = activeText ? [...committedLines, activeText] : committedLines;
      if (lines.length === 0) return;

      $getRoot().clear();
      $getRoot().append($createParagraphNode());

      onSubmit(lines.join("\n"));
      onSubmitted();
    });
  }, [editor, onSubmit, committedLines, onSubmitted]);

  useEffect(() => {
    return editor.registerCommand(
      KEY_ENTER_COMMAND,
      (event) => {
        if (event?.shiftKey) return false;
        event?.preventDefault();
        handleSubmit();
        return true;
      },
      COMMAND_PRIORITY_HIGH,
    );
  }, [editor, handleSubmit]);

  return null;
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/SubmitPlugin.test.jsx`
Expected: PASS (6 tests)

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/SubmitPlugin.jsx app/frontend/features/Chat/Box/__tests__/SubmitPlugin.test.jsx
git commit -m "feat: SubmitPlugin joins committed lines with the active line on submit"
```

---

### Task 5: `SendButton` — device-aware gesture + committed-lines submission

**Files:**
- Modify: `app/frontend/features/Chat/Box/SendButton.jsx`
- Modify: `app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`

**Interfaces:**
- Produces: `<SendButton onSubmit committedLines={string[]} onSubmitted={() => void} isTouch={boolean} />`. Desktop (`!isTouch`): plain `onClick`, fires immediately when enabled, no hold. Touch (`isTouch`): `useHoldGesture({ duration: 500, ... })` (down from `1000`). `hasText` (drives `disabled` and the aria-label choice) is `useEditorHasText() || committedLines.length > 0`. Submission logic mirrors `SubmitPlugin`'s (Task 4): joins `committedLines` + trimmed active text, calls `onSubmit`, then `onSubmitted()`.

- [ ] **Step 1: Update the failing/new tests**

In `app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`, update `renderSend` to pass through the new props, and add new test cases. Replace the `renderSend` helper:

```jsx
function renderSend(props = {}) {
  return render(
    <HoldStateProvider>
      <SendButton committedLines={[]} onSubmitted={jest.fn()} {...props} />
    </HoldStateProvider>,
  );
}
```

Update the existing hold-to-send tests that assert a 1000ms hold to instead cover the touch (500ms) path, and existing timing needs `isTouch: true` since desktop no longer holds. Replace the `"hold-to-send"` describe block's timing-dependent tests:

```jsx
  describe("hold-to-send (touch)", () => {
    it("does not call onSubmit on a short press", () => {
      const onSubmit = jest.fn();
      seedText("hello");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(200);
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
      });

      expect(onSubmit).not.toHaveBeenCalled();
    });

    it("calls onSubmit once after a 500ms hold", () => {
      const onSubmit = jest.fn();
      seedText("hello world");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700); // 150ms startDelay + 500ms duration + margin

      expect(onSubmit).toHaveBeenCalledTimes(1);
      expect(onSubmit).toHaveBeenCalledWith("hello world");
    });
  });

  describe("send (desktop)", () => {
    it("calls onSubmit immediately on click, no hold required", () => {
      const onSubmit = jest.fn();
      seedText("hello world");
      renderSend({ onSubmit, isTouch: false });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.click();
      });

      expect(onSubmit).toHaveBeenCalledTimes(1);
      expect(onSubmit).toHaveBeenCalledWith("hello world");
    });

    it("does not submit on click when disabled (no text)", () => {
      const onSubmit = jest.fn();
      seedText("");
      renderSend({ onSubmit, isTouch: false });
      flushUpdateListeners();

      act(() => {
        screen.getByRole("button").click();
      });

      expect(onSubmit).not.toHaveBeenCalled();
    });
  });

  describe("committed lines", () => {
    it("is enabled when committedLines is non-empty even with an empty active line", () => {
      seedText("");
      renderSend({ committedLines: ["show customers"] });
      flushUpdateListeners();

      expect(screen.getByRole("button")).not.toBeDisabled();
    });

    it("joins committed lines with the active line and calls onSubmitted, on desktop click", () => {
      const onSubmit = jest.fn();
      const onSubmitted = jest.fn();
      seedText("show customers");
      renderSend({
        onSubmit,
        onSubmitted,
        isTouch: false,
        committedLines: ["start new customer jerry"],
      });
      flushUpdateListeners();

      act(() => {
        screen.getByRole("button").click();
      });

      expect(onSubmit).toHaveBeenCalledWith("start new customer jerry\nshow customers");
      expect(onSubmitted).toHaveBeenCalled();
    });
  });
```

Remove (or leave — see note) the old single `"calls onSubmit once after a 1000ms hold"` / `"trims whitespace..."` tests that assumed a bare `renderSend()` (no `isTouch`) held for 1000ms; they no longer match desktop's instant-click behavior. Replace them with touch-mode equivalents inside the `"hold-to-send (touch)"` block above (the "trims whitespace" case, updated):

```jsx
    it("trims whitespace from text before passing to onSubmit", () => {
      const onSubmit = jest.fn();
      seedText("  trimmed  ");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700);

      expect(onSubmit).toHaveBeenCalledWith("trimmed");
    });
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`
Expected: FAIL — desktop click doesn't submit yet (still hold-gated at 1000ms); committed-lines cases fail.

- [ ] **Step 3: Update the implementation**

Replace the contents of `app/frontend/features/Chat/Box/SendButton.jsx`:

```jsx
import { useCallback, useEffect } from "react";
import { $getRoot, $createParagraphNode } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { useEditorHasText } from "./useEditorHasText";
import { useHoldGesture } from "./useHoldGesture";
import { useHoldState } from "./HoldStateContext";
import { useCareApp } from "@/features/Chat/CareAppContext";

export function SendButton({
  onSubmit = () => {},
  isTouch,
  committedLines = [],
  onSubmitted = () => {},
}) {
  const [editor] = useLexicalComposerContext();
  const hasText = useEditorHasText() || committedLines.length > 0;
  const { setHoldState, active } = useHoldState();
  const { cableConnected } = useCareApp();

  const onComplete = useCallback(() => {
    editor.update(() => {
      const activeText = $getRoot().getTextContent().trim();
      const lines = activeText ? [...committedLines, activeText] : committedLines;
      if (lines.length === 0) return;

      $getRoot().clear();
      $getRoot().append($createParagraphNode());

      onSubmit(lines.join("\n"));
      onSubmitted();
    });
  }, [editor, onSubmit, committedLines, onSubmitted]);

  const { progress, action, handlers } = useHoldGesture({
    duration: 500,
    onComplete,
    disabled: !hasText || !cableConnected || (active !== "idle" && active !== "submit"),
  });

  useEffect(() => {
    if (action === "holding") setHoldState({ active: "submit", progress });
    else if (active === "submit") setHoldState({ active: "idle", progress: 0 });
  }, [action, progress, active, setHoldState]);

  const isHolding = action === "holding";
  const disabled = !hasText || !cableConnected;

  const eventProps = isTouch ? handlers : { onClick: () => { if (!disabled) onComplete(); } };

  return (
    <button
      type="button"
      aria-label={isTouch ? "Hold to send (half a second)" : "Send"}
      title={isTouch ? "Hold to send" : "Send"}
      disabled={disabled}
      className={`flex shrink-0 items-center justify-center rounded-full transition size-11 ${isHolding ? "scale-95 opacity-80" : ""}`}
      style={{
        background: !cableConnected ? "var(--cc-danger)"
          : disabled ? "var(--cc-accent-disabled)"
          : "var(--cc-accent)",
        color: "var(--cc-accent-text)",
      }}
      onMouseEnter={(e) => {
        if (!disabled && !isHolding)
          e.currentTarget.style.background = "var(--cc-accent-hover)";
      }}
      onMouseLeave={(e) => {
        if (!disabled) e.currentTarget.style.background = "var(--cc-accent)";
      }}
      {...eventProps}
    >
      <svg viewBox="0 0 20 20" fill="currentColor" className="size-4 rotate-90">
        <path d="M10.894 2.553a1 1 0 0 0-1.788 0l-7 14a1 1 0 0 0 1.169 1.409l5-1.429A1 1 0 0 0 9 15.571V11a1 1 0 1 1 2 0v4.571a1 1 0 0 0 .725.962l5 1.428a1 1 0 0 0 1.17-1.408l-7-14Z" />
      </svg>
    </button>
  );
}
```

Note: the existing "accessibility" tests assert `screen.getByRole("button", { name: /hold to send/i })` and `screen.getByTitle("Hold to send")` with a bare `renderSend()` (no `isTouch`, so `isTouch` is `undefined`/falsy → desktop path → label is now `"Send"`, not `"Hold to send..."`). Update those two tests to pass `isTouch: true`:

```jsx
  describe("accessibility", () => {
    it("has an accessible aria-label", () => {
      renderSend({ isTouch: true });
      const btn = screen.getByRole("button", { name: /hold to send/i });
      expect(btn).toBeInTheDocument();
    });

    it("has a title attribute", () => {
      renderSend({ isTouch: true });
      expect(screen.getByTitle("Hold to send")).toBeInTheDocument();
    });
  });
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/SendButton.jsx app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx
git commit -m "feat: SendButton sends instantly on desktop, 500ms hold on touch"
```

---

### Task 6: `ClearButton` — resets `committedLines` too

**Files:**
- Modify: `app/frontend/features/Chat/Box/ClearButton.jsx`
- Modify: `app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`

**Interfaces:**
- Produces: `<ClearButton isTouch committedLines={string[]} onClearLines={() => void} />`. `hasText` (drives visibility and the hold's `disabled`) is `useEditorHasText() || committedLines.length > 0`. On hold-to-clear completion (still 3000ms, unchanged): clears the editor **and** calls `onClearLines()`.

- [ ] **Step 1: Update/add failing tests**

In `app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`, update `renderButton` to pass the new props through:

```jsx
function renderButton({ isTouch, committedLines = [], onClearLines = jest.fn() } = {}) {
  return render(
    <HoldStateProvider>
      <HoldStateSpy />
      <ClearButton isTouch={isTouch} committedLines={committedLines} onClearLines={onClearLines} />
    </HoldStateProvider>,
  );
}
```

Add a new describe block:

```jsx
  describe("committed lines", () => {
    it("stays visible when committedLines is non-empty even with an empty active line", () => {
      seedText("");
      renderButton({ committedLines: ["show customers"] });
      flushUpdateListeners();

      expect(screen.getByRole("button", { name: /clear/i })).toBeInTheDocument();
    });

    it("calls onClearLines after the full 3-second hold", () => {
      const onClearLines = jest.fn();
      seedText("hello");
      renderButton({ committedLines: ["show customers"], onClearLines });
      flushUpdateListeners();

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(3250);
        const cbs = window.__rafQueue;
        window.__rafQueue = [];
        cbs.forEach((cb) => cb(performance.now()));
      });

      expect(onClearLines).toHaveBeenCalled();
    });
  });
```

Note: this new describe block needs the same `beforeEach` fake-timer/RAF setup already present in the file's top-level `beforeEach` — no changes needed there since it already sets up `jest.useFakeTimers()` and the RAF queue globally per test.

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`
Expected: FAIL — `committedLines` prop not yet consumed; `onClearLines` never called.

- [ ] **Step 3: Update the implementation**

In `app/frontend/features/Chat/Box/ClearButton.jsx`, change the function signature and `hasText`/`onComplete`:

```jsx
export function ClearButton({ isTouch, committedLines = [], onClearLines = () => {} }) {
  const [editor] = useLexicalComposerContext();
  const hasText = useEditorHasText() || committedLines.length > 0;
  const { setHoldState, active } = useHoldState();

  const onComplete = useCallback(() => {
    editor.update(() => {
      $getRoot().clear();
      $getRoot().append($createParagraphNode());
    });
    onClearLines();
    editor.focus();
  }, [editor, onClearLines]);
```

Everything else in the file (the hold-gesture wiring, the word-deletion interval, the render/JSX) stays exactly as-is — the interval-based word-by-word deletion during the hold continues to operate on the active line only; `onClearLines()` only fires once, at full-hold completion, alongside the editor's own clear.

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/ClearButton.jsx app/frontend/features/Chat/Box/__tests__/ClearButton.test.jsx
git commit -m "feat: ClearButton also resets committed lines on hold-to-clear completion"
```

---

### Task 7: `SuggestionCards` — device-aware send shortcut + committed-lines guard

**Files:**
- Modify: `app/frontend/features/Chat/Box/SuggestionCards.jsx`
- Modify: `app/frontend/features/Chat/Box/__tests__/SuggestionCards.test.jsx`

**Interfaces:**
- Produces: `<SuggestionCards isTouch={boolean} committedLines={string[]} />` (both new props, both optional/defaulted). Internally, `SuggestionButton` gets the same two new props. The empty-card direct-send shortcut only engages when `committedLines.length === 0` (in addition to the existing `!isSlotted && rawText == ''` check) — otherwise holding/clicking an empty card while lines are queued would silently discard them. On `!isTouch`, the shortcut is a plain `onClick`; on `isTouch`, it's the existing `useHoldGesture` at `duration: 500` (down from `1000`).

- [ ] **Step 1: Update/add failing tests**

This file (`app/frontend/features/Chat/Box/__tests__/SuggestionCards.test.jsx`) has no `renderCards` helper — every existing test calls `render(<SuggestionCards />)` directly, with `useCareApp`/`useHoldState`/`useTemplateMatches`/etc. module-mocked at the top and a `connectedIdleContext(overrides)` helper for `useCareApp`'s return value (see the file's existing `beforeEach` and helpers). `useHoldGesture` itself is **not** mocked — it's the real hook — but this file's existing tests never drive it to full completion (they only dispatch a single `pointerdown` and check synchronous wiring). The new tests below need real fake-timer + RAF-queue handling for the touch-hold case, and a synchronous RAF stub for the desktop-click case (`requestAnimationFrame` is used unconditionally inside `onHoldComplete`, regardless of touch/desktop).

Add these two new `describe` blocks at the end of the `describe("SuggestionCards", ...)` block, using `ONE_MATCH` (already defined at the top of the file, a single non-slotted match: `{ label: "show customers", value: "show customers" }`):

```jsx
  describe("device-aware send shortcut", () => {
    let originalRAF;

    beforeEach(() => {
      originalRAF = window.requestAnimationFrame;
      window.requestAnimationFrame = jest.fn((cb) => {
        cb();
        return 0;
      });
    });

    afterEach(() => {
      window.requestAnimationFrame = originalRAF;
    });

    it("fires perform immediately on desktop click (no hold)", () => {
      const perform = jest.fn();
      useCareApp.mockReturnValue(connectedIdleContext({ perform }));
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards isTouch={false} committedLines={[]} />);

      const button = screen.getByRole("button");
      act(() => {
        button.click();
      });

      expect(perform).toHaveBeenCalledWith("ask", { message: "show customers" });
    });

    it("does not fire on desktop click when committedLines is non-empty", () => {
      const perform = jest.fn();
      useCareApp.mockReturnValue(connectedIdleContext({ perform }));
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards isTouch={false} committedLines={["show customers"]} />);

      const button = screen.getByRole("button");
      act(() => {
        button.click();
      });

      expect(perform).not.toHaveBeenCalled();
    });
  });

  describe("touch hold-to-send shortcut (500ms)", () => {
    beforeEach(() => {
      jest.useFakeTimers();
      jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
      window.__rafQueue = [];
      window.requestAnimationFrame = jest.fn((cb) => {
        window.__rafQueue.push(cb);
        return window.__rafQueue.length;
      });
      window.cancelAnimationFrame = jest.fn();
    });

    afterEach(() => {
      jest.useRealTimers();
    });

    function advanceAndFireRAF(ms) {
      act(() => {
        jest.advanceTimersByTime(ms);
        // Two passes: the first drains the hold's tick() (which may complete
        // and call onHoldComplete); onHoldComplete schedules a *second*,
        // nested requestAnimationFrame(() => perform(...)) call, which the
        // second pass drains. [Amended during implementation] — the original
        // single-pass version left that nested call queued but never
        // invoked, so "fires perform after a 500ms hold" failed with 0 calls
        // until this was fixed; verified against both the complete (700ms)
        // and incomplete (200ms) cases.
        for (let i = 0; i < 2; i++) {
          const cbs = window.__rafQueue;
          window.__rafQueue = [];
          cbs.forEach((cb) => cb(performance.now()));
        }
      });
    }

    it("fires perform after a 500ms hold", () => {
      const perform = jest.fn();
      useCareApp.mockReturnValue(connectedIdleContext({ perform }));
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards isTouch={true} committedLines={[]} />);

      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700); // 150ms startDelay + 500ms duration + margin

      expect(perform).toHaveBeenCalledWith("ask", { message: "show customers" });
    });

    it("does not fire on a short touch hold", () => {
      const perform = jest.fn();
      useCareApp.mockReturnValue(connectedIdleContext({ perform }));
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards isTouch={true} committedLines={[]} />);

      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(200);

      expect(perform).not.toHaveBeenCalled();
    });

    it("does not fire the touch hold shortcut when committedLines is non-empty", () => {
      const perform = jest.fn();
      useCareApp.mockReturnValue(connectedIdleContext({ perform }));
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards isTouch={true} committedLines={["show customers"]} />);

      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700);

      expect(perform).not.toHaveBeenCalled();
    });
  });
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/SuggestionCards.test.jsx`
Expected: FAIL — new props not yet consumed.

- [ ] **Step 3: Update the implementation**

In `app/frontend/features/Chat/Box/SuggestionCards.jsx`, update `SuggestionButton`:

```jsx
function SuggestionButton({ rawText, lastLine, match, onPointerDown, isTouch, committedLines }) {
  const isSlotted = match.slots?.length > 1;

  const { perform, setSending, thinking, sending, cableConnected } = useCareApp();

  const idle = !thinking && !sending;

  const onHoldComplete = useCallback(() => {
    if (!cableConnected) return;
    setSending(match.label);
    requestAnimationFrame(() => perform("ask", { message: match.label }));
  }, [perform, setSending, cableConnected]);

  const canDirectSend =
    cableConnected && idle && !isSlotted && rawText == '' && committedLines.length === 0;

  const { progress, action, handlers: holdHanlders } = useHoldGesture({
    duration: 500,
    onComplete: onHoldComplete,
    disabled: cableConnected && idle && (isSlotted || rawText != '' || committedLines.length > 0),
  });

  const isHolding = action === "holding";

  const desktopClickProps = { onClick: () => { if (canDirectSend) onHoldComplete(); } };

  return (
    <button
      key={match.label}
      type="button"
      onPointerDown={cableConnected && idle && (isSlotted || rawText != '') ? onPointerDown : null}
      className={clsx(
        // NOTE: base layout & shape
        "max-h-[85px] min-h-[44px]",
        "overflow-hidden rounded-xl",
        "px-3 py-2",
        "text-left text-sm font-medium",
        // NOTE: base surface — gradient fills in when connected+idle
        "from-white/60 to-white/40",
        "dark:from-zinc-700/60 dark:to-zinc-800/60",
        // NOTE: base shadow & backdrop
        "shadow-sm shadow-black/10 backdrop-blur-md",
        "dark:shadow-black/30",
        // NOTE: disconnected / busy: dim card
        "opacity-50",
        // NOTE: connected + idle: show gradient, full opacity, accent text
        cableConnected && idle && "bg-gradient-to-b opacity-100",
        cableConnected && idle && "text-[var(--cc-suggestion-text)]",
        // NOTE: non-slotted empty card: hold-to-send affordance + spin border
        canDirectSend && "cursor-pointer select-none touch-none animate-spin-border-5s",
        // NOTE: hold feedback
        cableConnected && idle && isHolding && "opacity-75 scale-[0.99]",
      )}
      style={{ border: "1px solid var(--cc-suggestion-border)" }}
      data-isslotted={isSlotted}
      {...(!isSlotted ? (canDirectSend && !isTouch ? desktopClickProps : holdHanlders) : {})}
    >
      <div className="line-clamp-3">
        {lastLine ? (
          <>
            <span>
              {match.label.slice(0, lastLine.length)}
            </span>
            <span className="text-zinc-300 dark:text-zinc-300">
              {highlightSlots(match.label.slice(lastLine.length))}
            </span>
          </>
        ) : (
          <span>
            {highlightSlots(match.label)}
          </span>
        )}
        {isTouch && canDirectSend && isHolding && (
          <div
            className="absolute bottom-0 left-0 h-0.5 rounded-full bg-emerald-400"
            style={{ width: `${progress * 100}%`, transition: "none" }}
          />
        )}
      </div>
    </button>
  )
}
```

**[Amended during implementation]** The line above originally read
`{...(!isSlotted ? (isTouch ? holdHanlders : desktopClickProps) : {})}`. That
version broke the pre-existing test `"does NOT call selectSuggestion on a
non-slotted card with rawText typed (holdHandlers spread overrides)"`:
`desktopClickProps` only carries `onClick`, so on desktop (`isTouch` falsy)
it no longer shadowed the earlier explicit `onPointerDown` attribute the way
`holdHanlders` always had — letting `selectSuggestion` leak through on a
typed-text card where it must not fire. Fixed to
`canDirectSend && !isTouch ? desktopClickProps : holdHanlders`, which only
takes the desktop-click branch when the direct-send shortcut is actually
engaged, and falls back to the old unconditional `holdHanlders` spread
(preserving the shadow-override) everywhere else. Verified: all 38
pre-existing `SuggestionCards` tests plus 5 new ones, 43/43 passing.

Update `SuggestionCards` to accept and thread the two new props, and delete the stale commented-out visibility gate:

```jsx
export function SuggestionCards({ isTouch, committedLines = [] }) {
  const [editor] = useLexicalComposerContext();
  const { cableConnected } = useCareApp();
  const { active: holdActive } = useHoldState();
  const [isFocused, setIsFocused] = useState(false);
  const [rawText, setRawText] = useState("");
```

(remove the two commented-out lines below the `console_log` call — `// NOTE: disabled, always show suggestions card`, `// const visible = ...`, `// if (!visible || matches.length === 0) return null;`)

And in the `matches.map(...)` render, pass the two props through:

```jsx
      {matches.map((match) => (
        <SuggestionButton
          key={match.label}
          rawText={rawText}
          lastLine={lastLine}
          match={match}
          isTouch={isTouch}
          committedLines={committedLines}
          onPointerDown={(e) => {
            e.preventDefault();
            selectSuggestion(editor, precedingText + match.value);
          }}
          />
      ))}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/SuggestionCards.test.jsx`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Box/SuggestionCards.jsx app/frontend/features/Chat/Box/__tests__/SuggestionCards.test.jsx
git commit -m "feat: SuggestionCards send shortcut is device-aware and guards queued lines"
```

---

### Task 8: Wire `committedLines` into `ChatBox`, render `QueuedChips`, always-on `DisconnectedBanner`

**Files:**
- Modify: `app/frontend/features/Chat/Box/index.jsx`
- Modify: `app/frontend/features/Chat/Box/__tests__/index.test.jsx`

**Interfaces:**
- Produces: `ChatBox` (public export, unchanged signature: `{ onSubmit, className, minHeight }`) now owns `committedLines` state and passes it, plus `commitLine`/`removeLine`/`resetLines` callbacks, into `Pill` and `SuggestionCards`. `Pill` no longer owns any new state itself — it's a pure prop-threading layer between `ChatBox` and its children (`QueuedChips`, `CommitLinePlugin`, `SubmitPlugin`, `SendButton`, `ClearButton`).

- [ ] **Step 1: Write the failing integration tests**

Add to `app/frontend/features/Chat/Box/__tests__/index.test.jsx` (find the `describe("keyboard submit", ...)` block added in Task 4's area, or add a new top-level describe near it):

```jsx
  describe("chip-based multi-line queue", () => {
    function setEditorText(text) {
      const { $getRoot } = require("lexical");
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => text),
        clear: jest.fn(),
        append: jest.fn(),
      });
    }

    function pressKey(name, eventProps = {}) {
      const handler = mockEditor.registeredCommands.get(name);
      let result;
      act(() => {
        result = handler({ preventDefault: jest.fn(), ...eventProps });
      });
      return result;
    }

    it("renders a chip after Shift+Enter and includes it in the eventual submission", () => {
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });

      setEditorText("start new customer jerry");
      pressKey("KEY_ENTER_COMMAND", { shiftKey: true });

      expect(screen.getByText("start new customer jerry")).toBeInTheDocument();

      setEditorText("show customers");
      pressKey("KEY_ENTER_COMMAND");

      expect(onSubmit).toHaveBeenCalledWith("start new customer jerry\nshow customers");
    });

    it("removing a chip excludes it from the eventual submission", async () => {
      const user = userEvent.setup();
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });

      setEditorText("start new customer jerry");
      pressKey("KEY_ENTER_COMMAND", { shiftKey: true });
      setEditorText("attendance: Alice is late");
      pressKey("KEY_ENTER_COMMAND", { shiftKey: true });

      await user.click(screen.getByRole("button", { name: /remove queued line 1/i }));

      setEditorText("show customers");
      pressKey("KEY_ENTER_COMMAND");

      expect(onSubmit).toHaveBeenCalledWith("attendance: Alice is late\nshow customers");
    });

    it("clears chips after a successful submit", () => {
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });

      setEditorText("show customers");
      pressKey("KEY_ENTER_COMMAND", { shiftKey: true });
      expect(screen.getByText("show customers")).toBeInTheDocument();

      setEditorText("");
      pressKey("KEY_ENTER_COMMAND");

      expect(screen.queryByText("show customers")).not.toBeInTheDocument();
    });
  });

```

`userEvent` is already imported at the top of this file (`import userEvent from "@testing-library/user-event";`, line 3) — no new import needed.

**This task also breaks five existing tests in this file; each must be updated in place, not left alongside contradictory new ones:**

**1. The `describe("DisconnectedBanner", ...)` block (around line 166)** currently asserts the banner is hidden on non-touch devices — that's exactly the behavior being removed. Replace the whole block:

```jsx
  describe("DisconnectedBanner", () => {
    it("is shown on non-touch devices when disconnected (now device-agnostic)", () => {
      useTouchDevice.mockReturnValue(false);
      renderChatBox();
      // cableConnected starts false (ActionCable mock never fires connected)
      expect(
        screen.getByText(/connection lost/i),
      ).toBeInTheDocument();
    });

    it("is hidden on non-touch devices when cable is connected", () => {
      useTouchDevice.mockReturnValue(false);
      renderChatBox();
      simulateConnected();
      expect(
        screen.queryByText(/connection lost/i),
      ).not.toBeInTheDocument();
    });

    it("is hidden on touch devices when cable is connected", () => {
      useTouchDevice.mockReturnValue(true);
      renderChatBox();
      simulateConnected();
      expect(
        screen.queryByText(/connection lost/i),
      ).not.toBeInTheDocument();
    });

    it("is shown on touch devices when cable is disconnected", () => {
      useTouchDevice.mockReturnValue(true);
      renderChatBox();
      // cableConnected is false by default — no simulateConnected() call
      expect(
        screen.getByText(/connection lost/i),
      ).toBeInTheDocument();
    });

    it("shows the warning icon alongside the banner text", () => {
      useTouchDevice.mockReturnValue(true);
      renderChatBox();
      // The ⚠ span is aria-hidden; the surrounding text is the visible signal
      expect(screen.getByText(/messages will resume when reconnected/i)).toBeInTheDocument();
    });
  });
```

**2. `"renders the send button"` (in `describe("basic render", ...)`, around line 158)** — `useTouchDevice` defaults to `false` in this file's top-level `beforeEach`, so this renders desktop mode, where `SendButton`'s aria-label is now `"Send"`, not `"Hold to send..."`. Update:

```jsx
    it("renders the send button", () => {
      renderChatBox();
      expect(
        screen.getByRole("button", { name: "Send" }),
      ).toBeInTheDocument();
    });
```

**3. `"send button is present when onSubmit is provided"` (in `describe("onSubmit forwarding", ...)`, around line 288)** — same label issue:

```jsx
    it("send button is present when onSubmit is provided — prop is wired to the send path", () => {
      // Touch: pointerdown → 500ms hold → onSubmit (SendButton.test.jsx). Desktop:
      // click → onSubmit immediately. Here we just verify the button renders,
      // confirming the prop reaches the component tree.
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });
      expect(screen.getByRole("button", { name: "Send" })).toBeInTheDocument();
    });
```

**4. `"does not submit on Shift+Enter, leaving it to insert a newline"` (in `describe("keyboard submit", ...)`, around line 331)** — Shift+Enter no longer inserts a raw line break; it now commits the line as a chip, and `CommitLinePlugin`'s handler returns `true` (it fully owns the event), not `false`. Replace:

```jsx
    it("does not submit on Shift+Enter — commits the line as a chip instead", () => {
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });
      setEditorText("Hello");

      const result = pressEnter({ shiftKey: true });

      expect(onSubmit).not.toHaveBeenCalled();
      expect(result).toBe(true);
      expect(screen.getByText("Hello")).toBeInTheDocument();
    });
```

**5. `"does not submit on short press of send button"` (around line 351)** — this renders in the file's default desktop mode (`useTouchDevice` → `false`), where `SendButton` no longer has any pointerdown/pointerup hold behavior at all (desktop is a plain instant click) and its aria-label is `"Send"`, not `"Hold to send..."` — `screen.getByRole("button", { name: /hold to send/i })` would throw. This test's original intent (a short press must not submit) only makes sense on the touch/hold path, so switch it to touch mode:

```jsx
  it("does not submit on short press of send button (touch)", () => {
    useTouchDevice.mockReturnValue(true);
    const { $getRoot } = require("lexical");
    $getRoot.mockReturnValue({
      getTextContent: jest.fn(() => "Hello"),
      clear: jest.fn(),
      append: jest.fn(),
    });
    const onSubmit = jest.fn();
    renderChatBox({ onSubmit });

    const sendBtn = screen.getByRole("button", { name: /hold to send/i });
    act(() => {
      sendBtn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    });
    act(() => {
      sendBtn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
    });

    expect(onSubmit).not.toHaveBeenCalled();
  });
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/index.test.jsx`
Expected: FAIL — no chips rendered yet, `Shift+Enter` still inserts a raw line break, banner still touch-gated.

- [ ] **Step 3: Update the implementation**

Replace the contents of `app/frontend/features/Chat/Box/index.jsx`:

```jsx
import { useCallback, useEffect, useRef, useState } from "react";
import clsx from "clsx";
import { LexicalComposer } from "@lexical/react/LexicalComposer";
import { PlainTextPlugin } from "@lexical/react/LexicalPlainTextPlugin";
import { ContentEditable } from "@lexical/react/LexicalContentEditable";
import { HistoryPlugin } from "@lexical/react/LexicalHistoryPlugin";
import { LexicalErrorBoundary } from "@lexical/react/LexicalErrorBoundary";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { SubmitPlugin } from "./SubmitPlugin";
import { CommitLinePlugin } from "./CommitLinePlugin";
import { FocusPlugin } from "./FocusPlugin";
import { SendButton } from "./SendButton";
import { ClearButton } from "./ClearButton";
import { QueuedChips } from "./QueuedChips";
import { HoldStateProvider, useHoldState } from "./HoldStateContext";
import { AutocompletePlugin } from "./AutocompletePlugin";
import { CyclingPlaceholder } from "./CyclingPlaceholder";
import { SuggestionCards } from "./SuggestionCards";
import { useTouchDevice } from "./useTouchDevice";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { selectSuggestion } from "./suggestionUtils";

function EditablePlugin({ enabled }) {
  const [editor] = useLexicalComposerContext();
  useEffect(() => {
    editor.setEditable(enabled);
  }, [editor, enabled]);
  return null;
}

function RegisterEditorPlugin() {
  const [editor] = useLexicalComposerContext();
  const { registerChatEditor } = useCareApp();
  useEffect(() => {
    registerChatEditor((text) => selectSuggestion(editor, text));
    return () => registerChatEditor(null);
  }, [editor, registerChatEditor]);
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

function Pill({
  focusRef,
  placeholderRef,
  onSubmit,
  minHeight,
  isTouch,
  committedLines,
  onCommitLine,
  onRemoveLine,
  onResetLines,
}) {
  const { active } = useHoldState();
  const { cableConnected } = useCareApp();

  return (
    <div
      className={clsx(
        "relative flex items-center gap-2 rounded-2xl px-4 py-2",
        !cableConnected ? "animate-spin-border-red-shimmering"
        : active === "submit" ? "animate-spin-border-success"
        : active === "clear" ? "animate-spin-border-red"
        : "cc-input-pill",
      )}
      onClick={() => focusRef.current?.()}
    >
      <div
        className="flex-1 overflow-y-auto text-sm"
        style={{
          color: "var(--cc-input-text)",
          maxHeight: "240px",
        }}
      >
        <QueuedChips lines={committedLines} onRemove={onRemoveLine} />
        <div className="flex flex-col justify-center" style={{ minHeight }}>
          <div className="relative">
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
        </div>
      </div>
      <HistoryPlugin />
      <FocusPlugin focusRef={focusRef} />
      <CommitLinePlugin onCommitLine={onCommitLine} />
      <SubmitPlugin onSubmit={onSubmit} committedLines={committedLines} onSubmitted={onResetLines} />
      <RegisterEditorPlugin />
      <EditablePlugin enabled={cableConnected} />
      <ClearButton isTouch={isTouch} committedLines={committedLines} onClearLines={onResetLines} />
      <SendButton
        onSubmit={onSubmit}
        isTouch={isTouch}
        committedLines={committedLines}
        onSubmitted={onResetLines}
      />
    </div>
  );
}

export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null);
  const placeholderRef = useRef(null);
  const isTouch = useTouchDevice();
  const { cableConnected } = useCareApp();

  const [committedLines, setCommittedLines] = useState([]);
  const commitLine = useCallback(
    (text) => setCommittedLines((prev) => [...prev, text]),
    [],
  );
  const removeLine = useCallback(
    (index) => setCommittedLines((prev) => prev.filter((_, i) => i !== index)),
    [],
  );
  const resetLines = useCallback(() => setCommittedLines([]), []);

  const handleSubmit = useCallback(
    (text) => {
      onSubmit(text);
    },
    [onSubmit],
  );

  return (
    <div
      className={clsx("sticky bottom-0 px-4 pb-3", className)}
      style={{ background: "var(--cc-app-bg)" }}
    >
      <LexicalComposer initialConfig={initialConfig}>
        <HoldStateProvider>
          {!cableConnected && <DisconnectedBanner />}
          <div className="relative mb-45">
            <Pill
              focusRef={focusRef}
              placeholderRef={placeholderRef}
              onSubmit={handleSubmit}
              minHeight={minHeight}
              isTouch={isTouch}
              committedLines={committedLines}
              onCommitLine={commitLine}
              onRemoveLine={removeLine}
              onResetLines={resetLines}
            />
            <SuggestionCards isTouch={isTouch} committedLines={committedLines} />
          </div>
        </HoldStateProvider>
      </LexicalComposer>
    </div>
  );
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `npx jest app/frontend/features/Chat/Box/__tests__/index.test.jsx`
Expected: PASS

- [ ] **Step 5: Run the full Box suite one more time**

Run: `npx jest app/frontend/features/Chat/Box`
Expected: PASS — every file in the folder, confirming Tasks 1–8 compose correctly end to end.

- [ ] **Step 6: Run rubocop/eslint on changed frontend files**

Run: `npx eslint 'app/frontend/features/Chat/Box/**/*.{js,jsx}'`
Expected: no new offenses. Fix any that appear before committing.

- [ ] **Step 7: Commit**

```bash
git add app/frontend/features/Chat/Box/index.jsx app/frontend/features/Chat/Box/__tests__/index.test.jsx
git commit -m "feat: ChatBox owns committedLines state; DisconnectedBanner shows on all devices"
```

---

## Manual verification (after Task 8)

Per this project's convention of checking real UI behavior before calling frontend work done:

```bash
bin/dev
```

Then, in the browser:
1. Type a line, press Shift+Enter → a numbered chip should appear, input clears for the next line.
2. Type a second line, Shift+Enter again → two chips.
3. Click a chip's "✕" → it disappears, the other chip and active line are untouched.
4. Type a third line, press Enter (desktop) → message sends instantly (no hold), chips clear, all three lines arrive as one multi-line message.
5. On a touch device (or Chrome DevTools device emulation with touch enabled) → confirm holding Send takes ~0.5s (not 1s) to fire, and tapping-and-releasing early does not send.
6. Simulate a dropped connection (e.g., throttle/kill ActionCable in DevTools) on a **desktop** viewport → confirm the red banner text now appears (previously desktop only showed the border shimmer).
