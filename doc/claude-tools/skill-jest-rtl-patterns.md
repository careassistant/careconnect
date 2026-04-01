/skill-creator

I want to create a SKILL called jest-rtl-patterns.

This skill teaches Claude how to write Jest + React Testing Library tests
for React components the way our team does it — testing real user behavior,
real DOM interactions, real data flow, and project-specific mock patterns.

Load this skill automatically when:
- Writing or reviewing Jest or React Testing Library tests
- Asked to add test coverage to any React component or hook
- Working inside __tests__/ or *.test.tsx / *.test.jsx files
- Implementing a React feature that requires tests

---

## Project Stack

This is a Rails app with a Vite-bundled React 19 frontend.
Frontend source lives in `app/frontend/`.

Key libraries:
- React 19, React Router 7, TypeScript
- @tanstack/react-query 5 — server state
- zustand 5 — client state
- lexical 0.41 — rich text editor
- @headlessui/react — accessible UI primitives
- @rails/actioncable — WebSocket subscriptions
- dayjs — date formatting
- i18n-js — internationalization
- framer-motion — animations
- @toon-format/toon — data format
- react-markdown + remark-gfm — markdown rendering

Test toolchain:
- Jest 30 with jsdom environment
- @testing-library/react 16 + @testing-library/user-event 14
- babel-jest for transform (babel.config.cjs)
- jest/jest.config.cjs (CommonJS)
- Path alias: `@/*` → `app/frontend/*`

---

## Core Philosophy

Test what the user sees and does — not how the component is implemented.
A passing test should mean the feature actually works from the user's perspective.

The guiding principle from RTL:
  "The more your tests resemble the way your software is used, the more
  confidence they can give you."

The hierarchy of preference:
1. Real component render + real user interactions — always preferred
2. Manual mocks via `jest/__mocks__/` directory for external libraries — preferred for I/O
3. jest.mock() only as a last resort — only for true external I/O
   (browser APIs with no jsdom support, native modules, analytics SDKs)

---

## Query Priority — Always Use in This Order

RTL provides many query methods. Always prefer queries that reflect
how a real user finds elements — by what they see, not by implementation detail.

Priority order (highest to lowest):

1. getByRole          — always first choice, reflects accessibility tree
2. getByLabelText     — for form inputs
3. getByPlaceholderText — only if no label exists
4. getByText          — for visible text content
5. getByDisplayValue  — for current value of inputs/selects
6. getByTitle         — for title attributes (used in this project for toolbar buttons)
7. getByAltText       — for images
8. getByTestId        — LAST RESORT only — add data-testid only when
                        no semantic query is possible

  // WRONG — brittle, tests implementation
  const button = container.querySelector('.submit-btn')
  const input = wrapper.find('Input')

  // RIGHT — tests what the user sees
  const button = screen.getByRole('button', { name: /submit/i })
  const input = screen.getByLabelText(/email address/i)

  // ACCEPTABLE in this project — querying by title for icon-only toolbar buttons
  screen.getByTitle('Customer queue')
  screen.getByTitle('Clear input')

### When document.querySelector is acceptable
Only when there is genuinely no semantic query available — for example,
testing the presence of animation elements that have no text or role:

  const dots = document.querySelectorAll('.animate-bounce')
  expect(dots).toHaveLength(3)

Avoid it for elements that have accessible text or roles.

---

## Interaction — Prefer userEvent, Use fireEvent Only for Edge Cases

userEvent simulates real browser behavior including focus, blur, keyboard
events, and pointer events in the correct sequence.
fireEvent is a lower-level utility that skips these — avoid it for user actions.

  // WRONG for user-initiated actions
  fireEvent.change(input, { target: { value: 'hello' } })
  fireEvent.click(button)

  // RIGHT for user-initiated actions
  const user = userEvent.setup()
  await user.type(input, 'hello')
  await user.click(screen.getByRole('button', { name: /submit/i }))

### When fireEvent is acceptable
Use fireEvent only for programmatic DOM events that don't correspond
to real user actions — such as mouseDown on document.body to test
outside-click dismissal:

  fireEvent.mouseDown(document.body)
  expect(screen.queryByTitle('Customer queue')).not.toBeInTheDocument()

Or when you need to test a specific low-level event handler (like mouseDown
on a button to prevent blur):

  fireEvent.mouseDown(screen.getByTitle('Clear input'))

---

## Test File Location and Naming

Tests live in `__tests__/` directories alongside the component they test:

  app/frontend/features/Chat/__tests__/index.test.jsx
  app/frontend/features/Chat/__tests__/Header.test.tsx
  app/frontend/features/Chat/Box/__tests__/index.test.jsx
  app/frontend/features/Chat/Conversation/__tests__/AIMessage.test.jsx

Convention:
- Use `.test.jsx` for JSX tests, `.test.tsx` for TypeScript tests
- Name the test file after the component file it tests
- Place `__tests__/` directories at the same level as the component

---

## Render Helpers — Inline Per Test File

This project does NOT use a shared `test-utils.ts` file.
Each test file defines its own render helper that wraps the component
with only the providers it needs.

### For components that need React Query:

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

### For components that need a custom context:

  function renderChatBox(props = {}) {
    return render(
      <AutocompleteProvider>
        <ChatBox {...props} />
      </AutocompleteProvider>
    )
  }

### For components that need default props:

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

### Rules for render helpers:
- Create a fresh QueryClient per render call — never share across tests
- Always set `retry: false` on QueryClient to prevent flaky error state tests
- Use `setQueryData` on the fresh client to seed initial data when needed:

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

---

## Mock System — `jest/__mocks__/` Directory with CommonJS Files

This project uses Jest's `moduleNameMapper` in `jest/jest.config.cjs` to map
external libraries to manual mock files under `jest/__mocks__/`.
All mock files are CommonJS (`.cjs`).

### Current mock inventory:

  jest/__mocks__/
  ├── @rails/actioncable.cjs          — WebSocket subscription mock
  ├── @tanstack/react-virtual.cjs     — Virtual scrolling mock
  ├── @toon-format/toon.cjs           — Data format mock
  ├── lexical.cjs                     — Editor commands/utilities mock
  ├── react-markdown.cjs              — Markdown component mock
  ├── remark-gfm.cjs                  — Markdown plugin mock
  └── lexical-react/
      ├── LexicalComposer.cjs
      ├── LexicalComposerContext.cjs   — Main editor mock (mockEditor)
      ├── LexicalContentEditable.cjs
      ├── LexicalPlainTextPlugin.cjs
      ├── LexicalHistoryPlugin.cjs
      └── LexicalErrorBoundary.cjs

### Mock pattern for new external libraries:

1. Create `jest/__mocks__/<package-name>.cjs`
2. Add the mapping in `jest/jest.config.cjs` under `moduleNameMapper`:

  moduleNameMapper: {
    '^<package-name>$': '<rootDir>/jest/__mocks__/<package-name>.cjs',
  }

3. Export jest.fn() stubs for only the APIs the component actually uses

### Example — ActionCable mock:

  // jest/__mocks__/@rails/actioncable.cjs
  const mockSubscription = { unsubscribe: jest.fn() }
  const mockConsumer = {
    subscriptions: { create: jest.fn(() => mockSubscription) },
  }
  module.exports = {
    createConsumer: jest.fn(() => mockConsumer),
    mockConsumer,
    mockSubscription,
  }

### When to create a new mock
Only mock external libraries that:
- Depend on browser APIs unavailable in jsdom (IntersectionObserver, ResizeObserver)
- Make network requests (ActionCable, fetch wrappers)
- Have complex DOM requirements that jsdom cannot satisfy (Lexical editor)
- Are heavy third-party SDKs with no test mode (analytics, tracking)

### Never mock
- Your own React components — render them for real
- Your own hooks — test them through the component that uses them
- React Query or Zustand — use their real implementations with test wrappers
- Utility functions you own — call them for real
- Props — pass real data, never mock prop functions unless testing a callback was called

---

## Testing Lexical Editor Components

The Lexical rich text editor is heavily mocked in this project.
The key mock is `mockEditor` from `@lexical/react/LexicalComposerContext`.

### Accessing the mock editor:

  import { mockEditor } from '@lexical/react/LexicalComposerContext'

### Simulating text input in Lexical:

  function simulateTyping(text) {
    const { $getRoot } = require('lexical')
    $getRoot.mockReturnValue({
      getTextContent: jest.fn(() => text),
      clear: jest.fn(),
      append: jest.fn(),
    })

    const listener =
      mockEditor.updateListeners[mockEditor.updateListeners.length - 1]
    act(() => {
      listener({ editorState: { read: (fn) => fn() } })
    })
  }

### Triggering Lexical editor commands (keyboard events):

  function triggerKey(commandName) {
    const handler = mockEditor.registeredCommands.get(commandName)
    const event = { preventDefault: jest.fn() }
    let result
    act(() => {
      result = handler(event)
    })
    return result
  }

  // Usage:
  triggerKey('KEY_ENTER_COMMAND')
  triggerKey('KEY_TAB_COMMAND')
  triggerKey('KEY_ARROW_DOWN_COMMAND')
  triggerKey('FOCUS_COMMAND')
  triggerKey('BLUR_COMMAND')

### Testing editor state updates:

  expect(mockEditor.update).toHaveBeenCalled()
  expect(mockEditor.focus).toHaveBeenCalled()

---

## Testing ActionCable WebSocket Subscriptions

Import the mock exports from the ActionCable mock:

  import { mockConsumer, mockSubscription } from '@rails/actioncable'

### Assert subscription was created:

  expect(mockConsumer.subscriptions.create).toHaveBeenCalledWith(
    'Assistant::ChatChannel',
    expect.any(Object)
  )

### Assert cleanup on unmount:

  const { unmount } = renderChat()
  unmount()
  expect(mockSubscription.unsubscribe).toHaveBeenCalled()

---

## Testing React Query Components

### Seed query cache with initial data:

  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  })
  queryClient.setQueryData(['assistant', 'messages'], {
    pages: [messages],
    pageParams: [0],
  })

### For async queries — use findBy* queries:

  render(<CandidateList />)
  expect(await screen.findByText('Jane Doe')).toBeInTheDocument()

---

## Test Data — Inline Objects

This project uses inline test data objects rather than builder/factory functions.
Keep data minimal — include only the fields the component actually reads.

  const now = new Date().toISOString()
  const messages = [
    { id: 1, role: 'ai', text: 'Hello there!', time: now },
    { id: 2, role: 'user', text: 'Hi AI!', time: now },
  ]

If the same data shape is needed in 3+ test files, extract a builder function
into a shared file at `app/frontend/__tests__/factories/`:

  // app/frontend/__tests__/factories/message.ts
  export const buildMessage = (overrides = {}) => ({
    id: 1,
    role: 'ai',
    text: 'Hello',
    time: new Date().toISOString(),
    ...overrides,
  })

---

## Async — Always Wait for Real DOM Updates

Never assert on elements that require async work without waiting.
Use findBy* queries (which return promises) instead of getBy* for async content.

  // WRONG — assertion runs before async render completes
  render(<CandidateList />)
  expect(screen.getByText('Jane Doe')).toBeInTheDocument()

  // RIGHT — waits for element to appear in the DOM
  render(<CandidateList />)
  expect(await screen.findByText('Jane Doe')).toBeInTheDocument()

For asserting state changes triggered by mock editor commands, wrap in act():

  act(() => {
    handler({ preventDefault: jest.fn() })
  })

For asserting async state changes after interactions:

  await waitFor(() => {
    expect(screen.getByRole('status')).toHaveTextContent('Hired')
  })

---

## Test Structure

### Describe and it naming rules
- describe — the component or hook name
- Nested describe blocks for meaningful states or feature areas
- it — what the user sees or experiences, written from user perspective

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

### Always clear mocks in beforeEach:

  beforeEach(() => {
    jest.clearAllMocks()
  })

### One assertion per it — preferred
Split unrelated assertions into separate it blocks.
Use multiple assertions only for tightly related DOM state.

### Extract helper functions within describe blocks when reused:

  describe('Toolbar', () => {
    function showToolbar() {
      const focusHandler = mockEditor.registeredCommands.get('FOCUS_COMMAND')
      act(() => { focusHandler() })
    }
    ...
  })

---

## What to Always Test in Each Layer

### Components
- Renders the correct content for each meaningful state
- User interactions trigger the correct UI changes
- Loading state is shown while async data is fetching
- Error state is shown when a request fails
- Empty state is shown when there is no data
- Accessibility: interactive elements are reachable by role and label
- Cleanup: subscriptions are unsubscribed on unmount

### Custom hooks
- Test through renderHook from RTL
- Real state transitions with act()
- Never test internal implementation — test what the hook returns

### Forms
- Validation errors appear after invalid submission attempt
- Valid submission calls the correct handler with correct values
- Submit button state (disabled/enabled) reflects form validity

### Async components (React Query)
- Loading state renders while fetching
- Success state renders correct data (seed via setQueryData or use findBy*)
- Error state renders when query fails
- Refetch behavior if applicable

### WebSocket components (ActionCable)
- Subscription is created with correct channel on mount
- Subscription is cleaned up on unmount
- Received messages update the UI

---

## What Never Belongs in a Test
- Snapshot tests for components with frequent UI changes
- Testing CSS classes or styles (except animation indicators with no accessible alternative)
- Testing that React state is set — test the DOM outcome instead
- Testing implementation details of third-party libraries
- Asserting on console.error or console.warn — fix the warning instead
- Mocking your own components, hooks, or utility functions

---

## Adding Tests for New Features

When adding a new feature under `app/frontend/features/`:

1. Create `__tests__/` directory alongside the component
2. Create the render helper with the providers the component needs
3. Write tests covering: default render, each meaningful state, user interactions, cleanup
4. If the feature uses a new external library that needs mocking:
   a. Create `jest/__mocks__/<library>.cjs` with minimal stubs
   b. Add `moduleNameMapper` entry in `jest/jest.config.cjs`
5. Run tests with `npm test` or `npx jest path/to/test`
6. Ensure all 72+ existing tests still pass
