const registeredCommands = new Map()

const mockEditor = {
  update: jest.fn((fn) => fn()),
  focus: jest.fn(),
  getRootElement: jest.fn(() => ({ blur: jest.fn() })),
  registerCommand: jest.fn((command, handler) => {
    const name = command?.toString?.() || command
    registeredCommands.set(name, handler)
    return () => { registeredCommands.delete(name) }
  }),
  registeredCommands,
}

module.exports = {
  useLexicalComposerContext: jest.fn(() => [mockEditor]),
  mockEditor,
}
