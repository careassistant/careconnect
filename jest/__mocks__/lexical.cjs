const mockRoot = {
  getTextContent: jest.fn(() => ''),
  clear: jest.fn(),
  append: jest.fn(),
}

module.exports = {
  $getRoot: jest.fn(() => mockRoot),
  $createParagraphNode: jest.fn(() => ({ append: jest.fn() })),
  $createTextNode: jest.fn((text) => ({ text, selectEnd: jest.fn() })),
  COMMAND_PRIORITY_HIGH: 3,
  COMMAND_PRIORITY_LOW: 1,
  KEY_ENTER_COMMAND: 'KEY_ENTER_COMMAND',
  KEY_TAB_COMMAND: 'KEY_TAB_COMMAND',
  KEY_ARROW_DOWN_COMMAND: 'KEY_ARROW_DOWN_COMMAND',
  KEY_ARROW_UP_COMMAND: 'KEY_ARROW_UP_COMMAND',
  KEY_ARROW_RIGHT_COMMAND: 'KEY_ARROW_RIGHT_COMMAND',
  FOCUS_COMMAND: 'FOCUS_COMMAND',
  BLUR_COMMAND: 'BLUR_COMMAND',
}
