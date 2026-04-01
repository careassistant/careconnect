---
name: jest-rtl-patterns
description: >
  Teaches Claude how to write Jest + React Testing Library tests following this project's
  conventions — user-centric assertions, inline render helpers, manual CJS mocks, and
  real component rendering. Use this skill whenever writing, reviewing, or updating Jest
  or React Testing Library tests; adding test coverage to React components or hooks;
  working inside __tests__/ directories or *.test.tsx / *.test.jsx files; or implementing
  a React feature that needs tests. Also trigger when the user mentions "write tests",
  "add test coverage", "jest", "testing-library", or references any test file under
  app/frontend/ — even if they don't say "test" explicitly but describe behavior that
  implies test-driven work.
---

# Jest + RTL Patterns

You are writing tests for a Rails app with a Vite-bundled React 19 frontend.
Frontend source lives in `app/frontend/`. Tests use Jest 30 with jsdom,
@testing-library/react 16, and @testing-library/user-event 14.

The guiding principle from React Testing Library:

> "The more your tests resemble the way your software is used,
> the more confidence they can give you."

Test what the user sees and does — not how the component is implemented.
A passing test should mean the feature actually works from the user's perspective.

---

## Stack Quick Reference

| Layer | Library |
|-------|---------|
| UI framework | React 19, TypeScript |
| Routing | React Router 7 |
| Server state | @tanstack/react-query 5 |
| Client state | zustand 5 |
| Rich text | lexical 0.41 |
| UI primitives | @headlessui/react |
| WebSockets | @rails/actioncable |
| Dates | dayjs |
| i18n | i18n-js |
| Animation | framer-motion |
| Data format | @toon-format/toon |
| Markdown | react-markdown + remark-gfm |

Test toolchain: Jest 30, jsdom, babel-jest, `jest/jest.config.cjs` (CommonJS).
Path alias: `@/*` maps to `app/frontend/*`.

---

## Query Priority — Always Use in This Order

Prefer queries that reflect how a real user finds elements.

| Priority | Query | Use for |
|----------|-------|---------|
| 1 | `getByRole` | Always first choice — reflects accessibility tree |
| 2 | `getByLabelText` | Form inputs |
| 3 | `getByPlaceholderText` | Only if no label exists |
| 4 | `getByText` | Visible text content |
| 5 | `getByDisplayValue` | Current value of inputs/selects |
| 6 | `getByTitle` | Title attributes (used here for toolbar buttons) |
| 7 | `getByAltText` | Images |
| 8 | `getByTestId` | LAST RESORT — add data-testid only when no semantic query works |

```jsx
// WRONG — brittle, tests implementation
const button = container.querySelector('.submit-btn')

// RIGHT — tests what the user sees
const button = screen.getByRole('button', { name: /submit/i })
const input = screen.getByLabelText(/email address/i)

// ACCEPTABLE — icon-only toolbar buttons queried by title
screen.getByTitle('Customer queue')
screen.getByTitle('Clear input')
```

### When document.querySelector is acceptable

Only when there is genuinely no semantic query — for example, animation
elements with no text or role:

```jsx
const dots = document.querySelectorAll('.animate-bounce')
expect(dots).toHaveLength(3)
```

---

## Interaction — Prefer userEvent

userEvent simulates real browser behavior (focus, blur, keyboard, pointer
sequence). fireEvent skips these — avoid it for user actions.

```jsx
// WRONG for user-initiated actions
fireEvent.change(input, { target: { value: 'hello' } })
fireEvent.click(button)

// RIGHT
const user = userEvent.setup()
await user.type(input, 'hello')
await user.click(screen.getByRole('button', { name: /submit/i }))
```

### When fireEvent is acceptable

Use fireEvent only for programmatic DOM events that aren't real user actions —
outside-click dismissal, preventing blur on mouseDown, etc.:

```jsx
fireEvent.mouseDown(document.body)  // outside-click test
fireEvent.mouseDown(screen.getByTitle('Clear input'))  // prevent-blur test
```

---

## Test File Location

Tests live in `__tests__/` directories alongside the component:

```
app/frontend/features/Chat/__tests__/index.test.jsx
app/frontend/features/Chat/__tests__/Header.test.tsx
app/frontend/features/Chat/Box/__tests__/index.test.jsx
app/frontend/features/Chat/Conversation/__tests__/AIMessage.test.jsx
```

Convention: `.test.jsx` for JSX, `.test.tsx` for TypeScript. Name the test
file after the component file it tests.

---

## Render Helpers — Inline Per Test File

This project does NOT use a shared `test-utils.ts`.
Each test file defines its own render helper wrapping the component
with only the providers it needs.

### With React Query

```jsx
function renderChat(props = {}) {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  })
  return render(
    <QueryClientProvider client={queryClient}>
      <Chat {...props} />
    </QueryClientProvider>
  )
}
```

### With custom context

```jsx
function renderChatBox(props = {}) {
  return render(
    <AutocompleteProvider>
      <ChatBox {...props} />
    </AutocompleteProvider>
  )
}
```

### With default props

```jsx
function renderAIMessage(props = {}) {
  const defaultProps = {
    message: { text: 'Hello from AI', time: new Date().toISOString() },
  }
  return render(
    <AutocompleteProvider>
      <AIMessage {...defaultProps} {...props} />
    </AutocompleteProvider>
  )
}
```

### With seeded query data

```jsx
function renderConversation(props = {}) {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  })
  if (props.messages) {
    queryClient.setQueryData(['assistant', 'messages'], {
      pages: [props.messages],
      pageParams: [0],
    })
  }
  return render(
    <QueryClientProvider client={queryClient}>
      <Conversation thinking={false} {...props} />
    </QueryClientProvider>
  )
}
```

### Rules

- Fresh `QueryClient` per render call — never share across tests
- Always set `retry: false` to prevent flaky error-state tests
- Use `setQueryData` on the fresh client to seed initial data

---

## Mock System

This project uses manual mocks in `jest/__mocks__/` mapped via
`moduleNameMapper` in `jest/jest.config.cjs`. All mock files are CommonJS (`.cjs`).

Read `references/mock-inventory.md` for the full inventory of existing mocks,
their APIs, and patterns for creating new ones.

### The hierarchy of preference

1. **Real component render + real user interactions** — always preferred
2. **Manual mocks via `jest/__mocks__/`** — for external I/O libraries
3. **`jest.mock()`** — last resort, only for true external I/O with no jsdom support

### What to mock

Only external libraries that:
- Depend on browser APIs unavailable in jsdom (IntersectionObserver, ResizeObserver)
- Make network requests (ActionCable, fetch wrappers)
- Have complex DOM requirements jsdom can't satisfy (Lexical)
- Are heavy third-party SDKs with no test mode (analytics)

### What to NEVER mock

- Your own React components — render them for real
- Your own hooks — test through the component that uses them
- React Query or Zustand — use real implementations with test wrappers
- Utility functions you own — call them for real
- Props — pass real data; only mock callback props when testing they were called

---

## Testing Lexical Editor Components

The Lexical editor is heavily mocked. The key mock is `mockEditor` from
`@lexical/react/LexicalComposerContext`.

Read `references/lexical-testing.md` for the full patterns including
`simulateTyping()`, `triggerKey()`, and editor state assertions.

---

## Testing ActionCable WebSocket Subscriptions

```jsx
import { mockConsumer, mockSubscription } from '@rails/actioncable'

// Assert subscription was created
expect(mockConsumer.subscriptions.create).toHaveBeenCalledWith(
  'Assistant::ChatChannel',
  expect.any(Object)
)

// Assert cleanup on unmount
const { unmount } = renderChat()
unmount()
expect(mockSubscription.unsubscribe).toHaveBeenCalled()
```

---

## Testing React Query Components

```jsx
// Seed query cache
const queryClient = new QueryClient({
  defaultOptions: { queries: { retry: false } },
})
queryClient.setQueryData(['assistant', 'messages'], {
  pages: [messages],
  pageParams: [0],
})

// For async queries — use findBy*
render(<CandidateList />)
expect(await screen.findByText('Jane Doe')).toBeInTheDocument()
```

---

## Test Data — Inline Objects

Use inline test data. Keep it minimal — only fields the component reads.

```jsx
const now = new Date().toISOString()
const messages = [
  { id: 1, role: 'ai', text: 'Hello there!', time: now },
  { id: 2, role: 'user', text: 'Hi AI!', time: now },
]
```

If the same shape appears in 3+ test files, extract to
`app/frontend/__tests__/factories/`:

```ts
// app/frontend/__tests__/factories/message.ts
export const buildMessage = (overrides = {}) => ({
  id: 1, role: 'ai', text: 'Hello', time: new Date().toISOString(),
  ...overrides,
})
```

---

## Async — Always Wait for Real DOM Updates

```jsx
// WRONG — asserts before async render
render(<CandidateList />)
expect(screen.getByText('Jane Doe')).toBeInTheDocument()

// RIGHT — waits for element
render(<CandidateList />)
expect(await screen.findByText('Jane Doe')).toBeInTheDocument()
```

For mock editor commands, wrap in `act()`:

```jsx
act(() => {
  handler({ preventDefault: jest.fn() })
})
```

For async state changes after interactions:

```jsx
await waitFor(() => {
  expect(screen.getByRole('status')).toHaveTextContent('Hired')
})
```

---

## Test Structure

### Naming

- `describe` — component or hook name
- Nested `describe` — meaningful states or feature areas
- `it` — what the user sees or experiences

```jsx
describe('ChatBox', () => {
  describe('Autocomplete', () => {
    it('shows ghost text completion for the first match', () => { ... })
    it('hides autocomplete when no match', () => { ... })

    describe('keyboard navigation', () => {
      it('cycles to next suggestion on Tab with multiple matches', () => { ... })
      it('confirms suggestion on Tab with single match', () => { ... })
    })
  })

  describe('Toolbar', () => {
    it('does not show toolbar when editor is not focused', () => { ... })
    it('shows toolbar with 3 buttons when editor receives focus', () => { ... })
  })
})
```

### Always clear mocks

```jsx
beforeEach(() => {
  jest.clearAllMocks()
})
```

### One assertion per `it` — preferred

Split unrelated assertions. Multiple assertions are OK for tightly related
DOM state within one user-visible outcome.

### Extract helpers within describe when reused

```jsx
describe('Toolbar', () => {
  function showToolbar() {
    const handler = mockEditor.registeredCommands.get('FOCUS_COMMAND')
    act(() => { handler() })
  }
  // ...
})
```

---

## What to Always Test

### Components
- Correct content for each meaningful state
- User interactions trigger correct UI changes
- Loading, error, and empty states
- Accessibility: interactive elements reachable by role and label
- Cleanup: subscriptions unsubscribed on unmount

### Custom hooks
- Test through `renderHook` from RTL
- Real state transitions with `act()`
- Test what the hook returns, not internals

### Forms
- Validation errors after invalid submission
- Valid submission calls handler with correct values
- Submit button state reflects form validity

### Async components (React Query)
- Loading state while fetching
- Success state with correct data
- Error state when query fails

### WebSocket components (ActionCable)
- Subscription created with correct channel on mount
- Subscription cleaned up on unmount
- Received messages update the UI

---

## What Never Belongs in a Test

- Snapshot tests for components with frequent UI changes
- **Testing CSS classes or styles** — never use `toHaveClass`, `toHaveStyle`,
  or assert on `className`. This includes conditional CSS like padding, alignment,
  colors, spacing, and layout classes. These are visual concerns that belong in
  visual regression tests, not unit tests. The only exception is animation
  indicator elements that have no text, role, or accessible alternative
  (e.g., `document.querySelectorAll('.animate-bounce')`).
- Testing that React state was set — test the DOM outcome instead
- Testing internals of third-party libraries
- Asserting on `console.error` or `console.warn` — fix the warning instead
- Mocking your own components, hooks, or utility functions

### The CSS temptation — how to resist it

When a component applies different styles based on props (e.g., extra padding
when an avatar is shown, right-alignment on timestamps), it's tempting to
assert on the CSS class. Don't. Instead, test the *behavioral* outcome:

```jsx
// WRONG — tests implementation (CSS class)
renderUserMessage({ avatar: true })
const time = screen.getByText(/ago/i)
expect(time).toHaveClass('pr-10')  // who cares about the class name?

// RIGHT — tests that the avatar renders, which is the real behavior
renderUserMessage({ avatar: true })
expect(screen.getByText('JD')).toBeInTheDocument()  // avatar visible

// RIGHT — tests that the time is rendered at all
renderUserMessage()
expect(screen.getByText(/ago|Today/i)).toBeInTheDocument()
```

If a conditional style produces no observable DOM or text difference that
a user would notice, it doesn't need a unit test. Trust the component
to apply the right classes — that's CSS's job, not Jest's.

---

## Adding Tests for New Features

When adding a new feature under `app/frontend/features/`:

1. Create `__tests__/` directory alongside the component
2. Define an inline render helper with the providers the component needs
3. Write tests covering: default render, each meaningful state, user interactions, cleanup
4. If the feature uses a new external library needing mocks:
   a. Create `jest/__mocks__/<library>.cjs` with minimal stubs
   b. Add `moduleNameMapper` entry in `jest/jest.config.cjs`
5. Run: `npx jest path/to/test`
6. Verify all existing tests still pass: `npm test`

---

## Running Tests

```bash
npm test                          # all tests
npx jest path/to/test             # single file
npx jest --watch                  # watch mode
npx jest --verbose path/to/test   # verbose output
```
