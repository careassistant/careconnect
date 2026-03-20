import { render, screen } from '@testing-library/react'
import { Conversation } from '../index'
import { mockVirtualizer } from '@tanstack/react-virtual'

const messages = [
  { id: 1, role: 'ai', text: 'Hello there!', time: '9:00 AM' },
  { id: 2, role: 'user', text: 'Hi AI!', time: '9:01 AM' },
]

describe('Conversation', () => {
  beforeEach(() => {
    jest.clearAllMocks()
    mockVirtualizer.getVirtualItems.mockReturnValue([])
    mockVirtualizer.getTotalSize.mockReturnValue(0)
  })

  it('renders without crashing when messages is empty', () => {
    render(<Conversation messages={[]} thinking={false} />)
  })

  it('renders virtual items from the virtualizer', () => {
    mockVirtualizer.getVirtualItems.mockReturnValue([
      { key: 1, index: 0, start: 0 },
      { key: 2, index: 1, start: 80 },
    ])
    mockVirtualizer.getTotalSize.mockReturnValue(160)

    render(<Conversation messages={messages} thinking={false} />)

    expect(screen.getByText('Hello there!')).toBeInTheDocument()
    expect(screen.getByText('Hi AI!')).toBeInTheDocument()
  })

  it('shows the thinking indicator when thinking is true', () => {
    render(<Conversation messages={[]} thinking={true} />)
    const dots = document.querySelectorAll('.animate-bounce')
    expect(dots).toHaveLength(3)
  })

  it('hides the thinking indicator when thinking is false', () => {
    render(<Conversation messages={[]} thinking={false} />)
    const dots = document.querySelectorAll('.animate-bounce')
    expect(dots).toHaveLength(0)
  })

  it('renders ai messages with AIMessage component', () => {
    mockVirtualizer.getVirtualItems.mockReturnValue([{ key: 1, index: 0, start: 0 }])

    render(<Conversation messages={[messages[0]]} thinking={false} />)
    expect(screen.getByText('Hello there!')).toBeInTheDocument()
    expect(screen.getByText('9:00 AM')).toBeInTheDocument()
  })

  it('renders user messages with UserMessage component', () => {
    mockVirtualizer.getVirtualItems.mockReturnValue([{ key: 2, index: 0, start: 0 }])

    render(<Conversation messages={[messages[1]]} thinking={false} />)
    expect(screen.getByText('Hi AI!')).toBeInTheDocument()
  })

  it('shows a sending indicator with the message text', () => {
    render(<Conversation messages={[]} thinking={false} sending="Booking appointment..." />)
    expect(screen.getByText('Booking appointment...')).toBeInTheDocument()
    const dots = document.querySelectorAll('.animate-bounce')
    expect(dots).toHaveLength(3)
  })

  it('does not show sending indicator when sending is falsy', () => {
    render(<Conversation messages={[]} thinking={false} />)
    expect(screen.queryByText('Booking appointment...')).not.toBeInTheDocument()
  })
})
