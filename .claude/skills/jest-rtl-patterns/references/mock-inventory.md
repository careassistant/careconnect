# Mock Inventory

All manual mocks live in `jest/__mocks__/` and are mapped via `moduleNameMapper`
in `jest/jest.config.cjs`. Files are CommonJS (`.cjs`).

## Table of Contents

- [Current mocks](#current-mocks)
- [ActionCable mock](#actioncable-mock)
- [Lexical mocks](#lexical-mocks)
- [React Virtual mock](#react-virtual-mock)
- [Markdown mocks](#markdown-mocks)
- [Toon Format mock](#toon-format-mock)
- [Creating a new mock](#creating-a-new-mock)

---

## Current mocks

```
jest/__mocks__/
├── @rails/actioncable.cjs
├── @tanstack/react-virtual.cjs
├── @toon-format/toon.cjs
├── lexical.cjs
├── react-markdown.cjs
├── remark-gfm.cjs
└── lexical-react/
    ├── LexicalComposer.cjs
    ├── LexicalComposerContext.cjs
    ├── LexicalContentEditable.cjs
    ├── LexicalPlainTextPlugin.cjs
    ├── LexicalHistoryPlugin.cjs
    └── LexicalErrorBoundary.cjs
```

---

## ActionCable mock

**File:** `jest/__mocks__/@rails/actioncable.cjs`

```js
const mockSubscription = { unsubscribe: jest.fn() }
const mockConsumer = {
  subscriptions: { create: jest.fn(() => mockSubscription) },
}
module.exports = {
  createConsumer: jest.fn(() => mockConsumer),
  mockConsumer,
  mockSubscription,
}
```

**Exports:** `createConsumer`, `mockConsumer`, `mockSubscription`

**Usage in tests:**
```jsx
import { mockConsumer, mockSubscription } from '@rails/actioncable'

// Assert subscription created
expect(mockConsumer.subscriptions.create).toHaveBeenCalledWith(
  'Assistant::ChatChannel',
  expect.any(Object)
)

// Assert cleanup
unmount()
expect(mockSubscription.unsubscribe).toHaveBeenCalled()
```

---

## Lexical mocks

The Lexical editor is split across multiple mock files because each
`@lexical/react` subpackage is a separate import.

### `lexical.cjs` — core utilities

Exports `jest.fn()` stubs for: `$getRoot`, `$createParagraphNode`,
`$createTextNode`, `COMMAND_PRIORITY_HIGH`, `KEY_ENTER_COMMAND`,
`KEY_TAB_COMMAND`, `KEY_ARROW_DOWN_COMMAND`, `KEY_ARROW_UP_COMMAND`,
`KEY_ESCAPE_COMMAND`, `FOCUS_COMMAND`, `BLUR_COMMAND`.

### `lexical-react/LexicalComposerContext.cjs` — the key mock

Exports `mockEditor` — a fake editor with:
- `registerCommand(command, handler)` — stores in `registeredCommands` Map
- `registerUpdateListener(fn)` — stores in `updateListeners` array
- `update(fn)` — calls fn immediately
- `focus()`, `blur()` — jest.fn() stubs
- `getEditorState().read(fn)` — calls fn immediately

Also exports `useLexicalComposerContext` hook returning `[mockEditor]`.

### Other lexical-react mocks

- `LexicalComposer.cjs` — renders children with no wrapper
- `LexicalContentEditable.cjs` — renders a `<div contentEditable>`
- `LexicalPlainTextPlugin.cjs` — renders nothing
- `LexicalHistoryPlugin.cjs` — renders nothing
- `LexicalErrorBoundary.cjs` — renders children

---

## React Virtual mock

**File:** `jest/__mocks__/@tanstack/react-virtual.cjs`

Mocks `useVirtualizer` returning:
- `getVirtualItems()` — returns empty array
- `getTotalSize()` — returns 0
- `measureElement` — jest.fn()

---

## Markdown mocks

- `react-markdown.cjs` — renders `props.children` in a `<div>`
- `remark-gfm.cjs` — returns a no-op function

---

## Toon Format mock

**File:** `jest/__mocks__/@toon-format/toon.cjs`

Mocks the `toon` function as `jest.fn((x) => x)` — passes through input.

---

## Creating a new mock

1. Create `jest/__mocks__/<package-name>.cjs` (CommonJS)
2. Add mapping in `jest/jest.config.cjs`:
   ```js
   moduleNameMapper: {
     '^<package-name>$': '<rootDir>/jest/__mocks__/<package-name>.cjs',
   }
   ```
3. Export `jest.fn()` stubs for only the APIs the component uses
4. Export named mocks (like `mockConsumer`) so tests can assert on them

### When to create a mock

Only for external libraries that:
- Need browser APIs jsdom lacks (IntersectionObserver, ResizeObserver)
- Make network requests (ActionCable, fetch)
- Have complex DOM needs jsdom can't handle (Lexical)
- Are heavy SDKs with no test mode (analytics)

### Pattern

```js
// jest/__mocks__/<library>.cjs
const mockThing = { doSomething: jest.fn() }

module.exports = {
  useThing: jest.fn(() => mockThing),
  mockThing,  // export for test assertions
}
```
