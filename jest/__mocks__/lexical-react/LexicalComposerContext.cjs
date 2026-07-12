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
  getEditorState: jest.fn(() => ({
    read: jest.fn((fn) => fn()),
  })),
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
