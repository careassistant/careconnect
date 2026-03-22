import { render, screen } from '@testing-library/react'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { Chat } from '../index'
import { mockConsumer, mockSubscription } from '@rails/actioncable'

function renderChat() {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  })
  return render(
    <QueryClientProvider client={queryClient}>
      <Chat />
    </QueryClientProvider>
  )
}

describe('Chat', () => {
  beforeEach(() => {
    jest.clearAllMocks()
  })

  it('renders the conversation area', () => {
    renderChat()
    expect(document.querySelector('[class*="flex"]')).toBeInTheDocument()
  })

  it('renders the chat box input', () => {
    renderChat()
    expect(screen.getByText('Type a message...')).toBeInTheDocument()
  })

  it('creates an ActionCable subscription on mount', () => {
    renderChat()
    expect(mockConsumer.subscriptions.create).toHaveBeenCalledWith(
      'Assistant::ChatChannel',
      expect.any(Object),
    )
  })

  it('unsubscribes from ActionCable on unmount', () => {
    const { unmount } = renderChat()
    unmount()
    expect(mockSubscription.unsubscribe).toHaveBeenCalled()
  })

  it('renders the conversation component', () => {
    renderChat()
    expect(document.querySelector('[class*="mx-auto"]')).toBeInTheDocument()
  })
})
