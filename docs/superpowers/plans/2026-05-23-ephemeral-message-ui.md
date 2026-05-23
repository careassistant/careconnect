# Ephemeral Message UI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Render ephemeral AI messages as a shimmering ghost bubble in the ThinkingIndicator slot, disappearing automatically when the next real message arrives.

**Architecture:** A new `EphemeralMessage` component renders the bubble with Tailwind's `animate-pulse` for shimmer. `Conversation/index.jsx` replaces its plain `ephemeralRef` with `useState` so changes trigger re-renders, and adds `EphemeralMessage` to the existing bottom slot alongside `ThinkingIndicator`.

**Tech Stack:** React, Tailwind CSS (animate-pulse, ring-dashed), Jest + React Testing Library

---

## File Map

| File | Action | Responsibility |
|------|--------|---------------|
| `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx` | Create | Shimmering ghost bubble component |
| `app/frontend/features/Chat/Conversation/index.jsx` | Modify | `ephemeralRef` → `useState`, add render slot |
| `app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx` | Create | Component rendering tests |

---

### Task 1: Create `EphemeralMessage` component with tests

**Files:**
- Create: `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx`
- Create: `app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx`

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react";
import { EphemeralMessage } from "../EphemeralMessage";

const makeMessage = (text) => ({
  id: "ephemeral-1",
  text,
  content: { status: "ephemeral" },
  time: Date.now(),
});

describe("EphemeralMessage", () => {
  it("renders the message text", () => {
    render(<EphemeralMessage message={makeMessage("Queuing the customer now...")} />);
    expect(screen.getByText("Queuing the customer now...")).toBeInTheDocument();
  });

  it("applies animate-pulse to the text", () => {
    render(<EphemeralMessage message={makeMessage("Processing...")} />);
    const text = screen.getByText("Processing...");
    expect(text).toHaveClass("animate-pulse");
  });

  it("does not render a timestamp", () => {
    render(<EphemeralMessage message={makeMessage("Processing...")} />);
    // MessageTime renders a <time> element — ephemeral messages must not have one
    expect(document.querySelector("time")).toBeNull();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect
npx jest --testPathPattern="EphemeralMessage" --no-coverage
```

Expected: FAIL — `EphemeralMessage` not found.

- [ ] **Step 3: Create the component**

Create `app/frontend/features/Chat/Conversation/EphemeralMessage.jsx`:

```jsx
export function EphemeralMessage({ message }) {
  return (
    <div className="flex items-end gap-2">
      <div className="overflow-hidden rounded-2xl rounded-bl-sm bg-white/60 px-4 py-2.5 shadow-sm ring-1 ring-dashed ring-zinc-300 dark:bg-zinc-800/60 dark:ring-zinc-600 min-w-[30%] max-w-[50%]">
        <p className="animate-pulse text-sm italic text-zinc-500 dark:text-zinc-400">
          {message.text}
        </p>
      </div>
    </div>
  );
}
```

- [ ] **Step 4: Run tests to verify they pass**

```bash
npx jest --testPathPattern="EphemeralMessage" --no-coverage
```

Expected: 3 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Chat/Conversation/EphemeralMessage.jsx \
        app/frontend/features/Chat/Conversation/__tests__/EphemeralMessage.test.jsx
git commit -m "feat: add EphemeralMessage shimmering bubble component"
```

---

### Task 2: Wire ephemeral state into `Conversation`

**Files:**
- Modify: `app/frontend/features/Chat/Conversation/index.jsx`

- [ ] **Step 1: Replace `ephemeralRef` with `useState`**

In `app/frontend/features/Chat/Conversation/index.jsx`, make these changes:

Remove line 26:
```js
const ephemeralRef = useRef(null);
```

Add after `const [showScrollBottom, setShowScrollBottom] = useState(false);` (line 29):
```js
const [ephemeralMsg, setEphemeralMsg] = useState(null);
```

- [ ] **Step 2: Update `addMessage` in `useImperativeHandle`**

Replace the existing `useImperativeHandle` block (lines 55–73):

```js
useImperativeHandle(
  ref,
  () => ({
    addMessage(msg) {
      if (msg.content?.status === "ephemeral") {
        setEphemeralMsg(msg);
        return;
      }
      setEphemeralMsg(null);
      queryClient.setQueryData(["assistant", "messages"], (old) => {
        if (!old) return { pages: [[msg]], pageParams: [0] };
        const pages = [...old.pages];
        pages[pages.length - 1] = [...pages[pages.length - 1], msg];
        return { ...old, pages };
      });
    },
  }),
  [queryClient, setEphemeralMsg],
);
```

- [ ] **Step 3: Add `EphemeralMessage` to the render slot**

Add the import at the top of the file alongside the other local imports:

```js
import { EphemeralMessage } from "./EphemeralMessage";
```

Replace the bottom slot (lines 155–158):

```jsx
<div className="px-4 py-2 relative w-[95%] mx-auto">
  {ephemeralMsg && <EphemeralMessage message={ephemeralMsg} />}
  {sending && <SendingMessage text={sending} />}
  {thinking && <ThinkingIndicator />}
</div>
```

- [ ] **Step 4: Remove unused `useRef` import if no other refs use it**

Check remaining refs in the file (`listRef`, `scrollMarginRef`, `lastMessageIdRef`) — `useRef` is still needed. No change required.

- [ ] **Step 5: Run the full frontend test suite**

```bash
npx jest --testPathPattern="Conversation" --no-coverage
```

Expected: All tests PASS.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Chat/Conversation/index.jsx
git commit -m "feat: render ephemeral messages in ThinkingIndicator slot"
```
