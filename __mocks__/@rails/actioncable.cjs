const mockSubscription = { unsubscribe: jest.fn() }
const mockConsumer = {
  subscriptions: {
    create: jest.fn(() => mockSubscription),
  },
}

module.exports = {
  createConsumer: jest.fn(() => mockConsumer),
  mockConsumer,
  mockSubscription,
}
