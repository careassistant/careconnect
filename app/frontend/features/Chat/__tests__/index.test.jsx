import { render, screen, act } from '@testing-library/react'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { Chat } from '../index'
import { mockConsumer, mockSubscription } from '@rails/actioncable'
import { mockEditor } from "@lexical/react/LexicalComposerContext"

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

  describe('catalog_services broadcast', () => {
    function getCapturedHandler() {
      return mockConsumer.subscriptions.create.mock.calls[0][1]
    }

    function simulateTyping(text) {
      const { $getRoot } = require("lexical");
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => text),
        clear: jest.fn(),
        append: jest.fn(),
      });
      const listener =
        mockEditor.updateListeners[mockEditor.updateListeners.length - 1];
      act(() => {
        listener({ editorState: { read: (fn) => fn() } });
      });
    }

    it('does not show start template service options before any catalog_services broadcast', () => {
      renderChat()
      simulateTyping('start h')
      expect(screen.queryByLabelText('autocomplete')).not.toBeInTheDocument()
    })

    it('updates autocomplete service options when catalog_services is received', () => {
      renderChat()

      act(() => {
        getCapturedHandler().received({ catalog_services: [{ name: 'haircut' }, { name: 'massage' }] })
      })
      simulateTyping('start ')

      expect(screen.queryByLabelText('autocomplete')).toBeInTheDocument()
      expect(screen.queryByLabelText('autocomplete')).toHaveTextContent('haircut session [customer]')
    })

    it('shows new service names in autocomplete after catalog_services broadcast', () => {
      renderChat()

      act(() => {
        getCapturedHandler().received({ catalog_services: [{ name: 'manicure' }, { name: 'pedicure' }] })
      })
      simulateTyping('start m')

      expect(screen.queryByLabelText('autocomplete')).toHaveTextContent('anicure session [customer]')
    })
  })
})
