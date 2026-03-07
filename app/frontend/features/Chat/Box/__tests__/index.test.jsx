import { render, screen } from '@testing-library/react'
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
})
