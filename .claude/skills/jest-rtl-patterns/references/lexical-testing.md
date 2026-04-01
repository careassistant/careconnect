# Testing Lexical Editor Components

The Lexical rich text editor is heavily mocked in this project.
The key mock is `mockEditor` from `@lexical/react/LexicalComposerContext`.

---

## Accessing the mock editor

```jsx
import { mockEditor } from '@lexical/react/LexicalComposerContext'
```

`mockEditor` exposes:
- `registeredCommands` — Map of command name to handler
- `updateListeners` — Array of registered update listener functions
- `update(fn)` — calls fn synchronously
- `focus()` / `blur()` — jest.fn() stubs
- `registerCommand(command, handler)` — stores handler in the Map
- `registerUpdateListener(fn)` — pushes to the array
- `getEditorState().read(fn)` — calls fn synchronously

---

## Simulating text input

Lexical doesn't use native input events. Simulate typing by:
1. Mocking `$getRoot` to return the desired text
2. Triggering the most recent update listener

```jsx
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
```

---

## Triggering keyboard commands

Lexical handles keyboard events through a command system.
Use `registeredCommands` to get the handler and invoke it:

```jsx
function triggerKey(commandName) {
  const handler = mockEditor.registeredCommands.get(commandName)
  const event = { preventDefault: jest.fn() }
  let result
  act(() => {
    result = handler(event)
  })
  return result
}
```

### Available commands

| Command | Simulates |
|---------|-----------|
| `KEY_ENTER_COMMAND` | Enter key press |
| `KEY_TAB_COMMAND` | Tab key press |
| `KEY_ARROW_DOWN_COMMAND` | Down arrow |
| `KEY_ARROW_UP_COMMAND` | Up arrow |
| `KEY_ESCAPE_COMMAND` | Escape key |
| `FOCUS_COMMAND` | Editor gains focus |
| `BLUR_COMMAND` | Editor loses focus |

### Usage examples

```jsx
// Submit message on Enter
triggerKey('KEY_ENTER_COMMAND')

// Navigate autocomplete
triggerKey('KEY_ARROW_DOWN_COMMAND')
triggerKey('KEY_TAB_COMMAND')

// Show/hide toolbar
triggerKey('FOCUS_COMMAND')
triggerKey('BLUR_COMMAND')
```

---

## Asserting editor state

```jsx
// Editor was updated (e.g., text cleared after submit)
expect(mockEditor.update).toHaveBeenCalled()

// Editor was focused (e.g., after selecting a suggestion)
expect(mockEditor.focus).toHaveBeenCalled()
```

---

## Full example: testing autocomplete

```jsx
describe('Autocomplete', () => {
  beforeEach(() => {
    jest.clearAllMocks()
  })

  it('shows ghost text completion for the first match', () => {
    renderChatBox()
    simulateTyping('/hel')

    expect(screen.getByText('lo')).toBeInTheDocument()  // ghost text
  })

  it('confirms suggestion on Tab with single match', () => {
    renderChatBox()
    simulateTyping('/hel')
    triggerKey('KEY_TAB_COMMAND')

    expect(mockEditor.update).toHaveBeenCalled()
  })

  it('cycles to next suggestion on Tab with multiple matches', () => {
    renderChatBox()
    simulateTyping('/')  // shows all commands

    triggerKey('KEY_TAB_COMMAND')  // first
    triggerKey('KEY_TAB_COMMAND')  // second

    // Assert the displayed suggestion changed
  })
})
```

---

## Common patterns

### Testing toolbar visibility on focus/blur

```jsx
describe('Toolbar', () => {
  function showToolbar() {
    const handler = mockEditor.registeredCommands.get('FOCUS_COMMAND')
    act(() => { handler() })
  }

  function hideToolbar() {
    const handler = mockEditor.registeredCommands.get('BLUR_COMMAND')
    act(() => { handler() })
  }

  it('shows toolbar when editor is focused', () => {
    renderChatBox()
    showToolbar()
    expect(screen.getByTitle('Customer queue')).toBeInTheDocument()
  })

  it('hides toolbar on blur', () => {
    renderChatBox()
    showToolbar()
    hideToolbar()
    expect(screen.queryByTitle('Customer queue')).not.toBeInTheDocument()
  })
})
```

### Testing Enter to submit

```jsx
it('submits the message on Enter', () => {
  renderChatBox()
  simulateTyping('Hello')
  const result = triggerKey('KEY_ENTER_COMMAND')

  expect(result).toBe(true)  // event was handled
  expect(mockEditor.update).toHaveBeenCalled()  // editor cleared
})
```
