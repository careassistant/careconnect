const registeredCommands = new Map()
const updateListeners = []

const mockEditor = {
  update: jest.fn((fn) => fn()),
  focus: jest.fn(),
  setEditable: jest.fn(),
  getRootElement: jest.fn(() => ({ blur: jest.fn() })),
  registerCommand: jest.fn((command, handler) => {
    const name = command?.toString?.() || command
    registeredCommands.set(name, handler)
    return () => { registeredCommands.delete(name) }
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
