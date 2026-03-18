const mockEditor = {
  update: jest.fn((fn) => fn()),
  focus: jest.fn(),
  registerCommand: jest.fn(() => () => {}),
}

module.exports = {
  useLexicalComposerContext: jest.fn(() => [mockEditor]),
  mockEditor,
}
