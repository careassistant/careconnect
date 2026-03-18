const mockVirtualizer = {
  getVirtualItems: jest.fn(() => []),
  getTotalSize: jest.fn(() => 0),
  measureElement: jest.fn(),
  scrollToIndex: jest.fn(),
  options: { scrollMargin: 0 },
}

module.exports = {
  useWindowVirtualizer: jest.fn(() => mockVirtualizer),
  mockVirtualizer,
}
