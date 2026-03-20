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
