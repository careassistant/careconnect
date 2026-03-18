const mockRoot = {
  getTextContent: jest.fn(() => ''),
  clear: jest.fn(),
  append: jest.fn(),
}

module.exports = {
  $getRoot: jest.fn(() => mockRoot),
  $createParagraphNode: jest.fn(() => ({})),
  COMMAND_PRIORITY_HIGH: 3,
  KEY_ENTER_COMMAND: 'KEY_ENTER_COMMAND',
}
