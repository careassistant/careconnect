const mockRoot = {
  getTextContent: jest.fn(() => ''),
  clear: jest.fn(),
  append: jest.fn(),
}

module.exports = {
  $getRoot: jest.fn(() => mockRoot),
  $createParagraphNode: jest.fn(() => ({})),
  COMMAND_PRIORITY_HIGH: 3,
  COMMAND_PRIORITY_LOW: 1,
  KEY_ENTER_COMMAND: 'KEY_ENTER_COMMAND',
  FOCUS_COMMAND: 'FOCUS_COMMAND',
  BLUR_COMMAND: 'BLUR_COMMAND',
}
