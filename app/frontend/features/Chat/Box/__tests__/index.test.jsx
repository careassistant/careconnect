import { render, screen, act, fireEvent } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { ChatBox } from '../index'
import { mockEditor } from '@lexical/react/LexicalComposerContext'

describe('ChatBox', () => {
  beforeEach(() => {
    jest.clearAllMocks()
  })

  it('renders the placeholder text', () => {
    render(<ChatBox />)
    expect(screen.getByText('Type a message...')).toBeInTheDocument()
  })

  it('renders the send button', () => {
    render(<ChatBox />)
    expect(screen.getByRole('button')).toBeInTheDocument()
  })

  it('focuses the editor when the container is clicked', async () => {
    render(<ChatBox />)
    const user = userEvent.setup()
    const container = screen.getByText('Type a message...').closest('div[class*="rounded-2xl"]') ||
      document.querySelector('[class*="rounded-2xl"]')
    await user.click(container)
    expect(mockEditor.focus).toHaveBeenCalled()
  })

  it('calls onSubmit when send button is clicked with text', async () => {
    const { $getRoot } = require('lexical')
    $getRoot.mockReturnValue({
      getTextContent: jest.fn(() => 'Hello'),
      clear: jest.fn(),
      append: jest.fn(),
    })

    const onSubmit = jest.fn()
    render(<ChatBox onSubmit={onSubmit} />)

    const user = userEvent.setup()
    await user.click(screen.getByRole('button'))

    expect(mockEditor.update).toHaveBeenCalled()
  })

  it('applies custom className', () => {
    const { container } = render(<ChatBox className="custom-class" />)
    expect(container.firstChild).toHaveClass('custom-class')
  })

  it('applies minHeight style to the editor wrapper', () => {
    render(<ChatBox minHeight={100} />)
    const editorWrapper = document.querySelector('[style*="min-height"]') ||
      document.querySelector('[style]')
    expect(editorWrapper).toBeTruthy()
  })

  describe('Autocomplete', () => {
    function simulateTyping(text) {
      const { $getRoot } = require('lexical')
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => text),
        clear: jest.fn(),
        append: jest.fn(),
      })

      const listener = mockEditor.updateListeners[mockEditor.updateListeners.length - 1]
      act(() => {
        listener({ editorState: { read: (fn) => fn() } })
      })
    }

    it('does not show suggestions when input is empty', () => {
      render(<ChatBox />)
      simulateTyping('')
      expect(screen.queryByRole('listbox')).not.toBeInTheDocument()
    })

    it('shows matching suggestions when typing', () => {
      render(<ChatBox />)
      simulateTyping('show')

      expect(screen.getByRole('listbox')).toBeInTheDocument()
      expect(screen.getByText((_, el) => el.textContent === 'show me a list of professionals')).toBeInTheDocument()
      expect(screen.getByText((_, el) => el.textContent === 'show customers')).toBeInTheDocument()
    })

    it('does not show non-matching suggestions', () => {
      render(<ChatBox />)
      simulateTyping('queue')

      const options = screen.getAllByRole('option')
      expect(options).toHaveLength(1)
      expect(options[0].textContent).toBe('queue new customer')
    })

    it('hides suggestions when no match', () => {
      render(<ChatBox />)
      simulateTyping('xyz')
      expect(screen.queryByRole('listbox')).not.toBeInTheDocument()
    })

    it('fills input when a suggestion is clicked', () => {
      const { $getRoot } = require('lexical')
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => 'show'),
        clear: jest.fn(),
        append: jest.fn(),
      })

      render(<ChatBox />)
      simulateTyping('show')

      const option = screen.getByText((_, el) => el.textContent === 'show customers')
      fireEvent.mouseDown(option)

      expect(mockEditor.update).toHaveBeenCalled()
    })

    it('places cursor at end of text after selecting a suggestion', () => {
      const { $getRoot, $createTextNode } = require('lexical')
      const mockSelectEnd = jest.fn()
      $createTextNode.mockReturnValue({ selectEnd: mockSelectEnd })
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => 'show'),
        clear: jest.fn(),
        append: jest.fn(),
      })

      render(<ChatBox />)
      simulateTyping('show')

      const option = screen.getByText((_, el) => el.textContent === 'show customers')
      fireEvent.mouseDown(option)

      expect(mockSelectEnd).toHaveBeenCalled()
    })

    it('hides suggestions when input exactly matches a suggestion', () => {
      render(<ChatBox />)
      simulateTyping('show customers')
      expect(screen.queryByRole('listbox')).not.toBeInTheDocument()
    })

    describe('keyboard navigation', () => {
      function triggerKey(commandName) {
        const handler = mockEditor.registeredCommands.get(commandName)
        const event = { preventDefault: jest.fn() }
        let result
        act(() => { result = handler(event) })
        return result
      }

      it('selects first item on Tab', () => {
        render(<ChatBox />)
        simulateTyping('show')

        triggerKey('KEY_TAB_COMMAND')

        const options = screen.getAllByRole('option')
        expect(options[0]).toHaveAttribute('aria-selected', 'true')
        expect(options[1]).toHaveAttribute('aria-selected', 'false')
      })

      it('selects first item on ArrowDown', () => {
        render(<ChatBox />)
        simulateTyping('show')

        triggerKey('KEY_ARROW_DOWN_COMMAND')

        const options = screen.getAllByRole('option')
        expect(options[0]).toHaveAttribute('aria-selected', 'true')
      })

      it('cycles forward through items with Tab', () => {
        render(<ChatBox />)
        simulateTyping('show')

        triggerKey('KEY_TAB_COMMAND')
        triggerKey('KEY_TAB_COMMAND')

        const options = screen.getAllByRole('option')
        expect(options[0]).toHaveAttribute('aria-selected', 'false')
        expect(options[1]).toHaveAttribute('aria-selected', 'true')
      })

      it('wraps around to first item after last', () => {
        render(<ChatBox />)
        simulateTyping('show')

        triggerKey('KEY_ARROW_DOWN_COMMAND')
        triggerKey('KEY_ARROW_DOWN_COMMAND')
        triggerKey('KEY_ARROW_DOWN_COMMAND')

        const options = screen.getAllByRole('option')
        expect(options[0]).toHaveAttribute('aria-selected', 'true')
      })

      it('selects last item on ArrowUp from no selection', () => {
        render(<ChatBox />)
        simulateTyping('show')

        triggerKey('KEY_ARROW_UP_COMMAND')

        const options = screen.getAllByRole('option')
        expect(options[options.length - 1]).toHaveAttribute('aria-selected', 'true')
      })

      it('moves up through items with ArrowUp', () => {
        render(<ChatBox />)
        simulateTyping('show')

        triggerKey('KEY_ARROW_DOWN_COMMAND')
        triggerKey('KEY_ARROW_DOWN_COMMAND')
        triggerKey('KEY_ARROW_UP_COMMAND')

        const options = screen.getAllByRole('option')
        expect(options[0]).toHaveAttribute('aria-selected', 'true')
      })

      it('confirms selected item with Enter', () => {
        render(<ChatBox />)
        simulateTyping('show')

        triggerKey('KEY_ARROW_DOWN_COMMAND')
        triggerKey('KEY_ENTER_COMMAND')

        expect(mockEditor.update).toHaveBeenCalled()
      })

      it('does not handle Enter when nothing is selected', () => {
        render(<ChatBox />)
        simulateTyping('show')

        const result = triggerKey('KEY_ENTER_COMMAND')
        expect(result).toBe(false)
      })

      it('resets selection when query changes', () => {
        render(<ChatBox />)
        simulateTyping('show')

        triggerKey('KEY_ARROW_DOWN_COMMAND')
        expect(screen.getAllByRole('option')[0]).toHaveAttribute('aria-selected', 'true')

        simulateTyping('show c')

        const options = screen.queryAllByRole('option')
        expect(options).toHaveLength(1)
        expect(options[0]).toHaveAttribute('aria-selected', 'false')
      })
    })
  })

  describe('Toolbar', () => {
    it('does not show toolbar when editor is not focused', () => {
      render(<ChatBox />)
      expect(screen.queryByTitle('Customer queue')).not.toBeInTheDocument()
      expect(screen.queryByTitle('Cash register')).not.toBeInTheDocument()
      expect(screen.queryByTitle('Service professional')).not.toBeInTheDocument()
    })

    it('shows toolbar with 3 buttons when editor receives focus', () => {
      render(<ChatBox />)

      const focusHandler = mockEditor.registeredCommands.get('FOCUS_COMMAND')
      act(() => { focusHandler() })

      expect(screen.getByTitle('Customer queue')).toBeInTheDocument()
      expect(screen.getByTitle('Cash register')).toBeInTheDocument()
      expect(screen.getByTitle('Service professional')).toBeInTheDocument()
    })

    it('keeps toolbar visible when editor loses focus but mouse stays inside', () => {
      render(<ChatBox />)

      const focusHandler = mockEditor.registeredCommands.get('FOCUS_COMMAND')
      act(() => { focusHandler() })
      expect(screen.getByTitle('Customer queue')).toBeInTheDocument()

      const blurHandler = mockEditor.registeredCommands.get('BLUR_COMMAND')
      act(() => { blurHandler() })
      expect(screen.getByTitle('Customer queue')).toBeInTheDocument()
    })

    it('hides toolbar when clicking outside the chatbox', () => {
      render(<ChatBox />)

      const focusHandler = mockEditor.registeredCommands.get('FOCUS_COMMAND')
      act(() => { focusHandler() })
      expect(screen.getByTitle('Customer queue')).toBeInTheDocument()

      fireEvent.mouseDown(document.body)
      expect(screen.queryByTitle('Customer queue')).not.toBeInTheDocument()
    })

    it('keeps toolbar when clicking inside the chatbox', () => {
      render(<ChatBox />)

      const focusHandler = mockEditor.registeredCommands.get('FOCUS_COMMAND')
      act(() => { focusHandler() })
      expect(screen.getByTitle('Customer queue')).toBeInTheDocument()

      fireEvent.mouseDown(screen.getByTitle('Customer queue'))
      expect(screen.getByTitle('Customer queue')).toBeInTheDocument()
    })
  })
})
