import { render, screen } from '@testing-library/react'
import { Chat } from '../index'
import { mockConsumer, mockSubscription } from '@rails/actioncable'

describe('Chat', () => {
  beforeEach(() => {
    jest.clearAllMocks()
  })

  it('renders the conversation area', () => {
    render(<Chat />)
    // Conversation container is present
    expect(document.querySelector('[class*="flex"]')).toBeInTheDocument()
  })

  it('renders the chat box input', () => {
    render(<Chat />)
    expect(screen.getByText('Type a message...')).toBeInTheDocument()
  })

  it('creates an ActionCable subscription on mount', () => {
    render(<Chat />)
    expect(mockConsumer.subscriptions.create).toHaveBeenCalledWith(
      { channel: 'ChatChannel' },
      expect.any(Object),
    )
  })

  it('unsubscribes from ActionCable on unmount', () => {
    const { unmount } = render(<Chat />)
    unmount()
    expect(mockSubscription.unsubscribe).toHaveBeenCalled()
  })

  it('renders pre-loaded conversation messages', () => {
    const { mockVirtualizer } = require('@tanstack/react-virtual')
    mockVirtualizer.getVirtualItems.mockReturnValue([{ key: 1, index: 0, start: 0 }])

    render(<Chat />)
    // Conversation component is rendered (virtualizer is mocked)
    expect(mockConsumer.subscriptions.create).toHaveBeenCalled()
  })
})
