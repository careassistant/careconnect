import { render, screen } from '@testing-library/react'
import { AIMessage } from '../AIMessage'

describe('AIMessage', () => {
  const defaultProps = { text: 'Hello from AI', time: '9:00 AM' }

  it('renders the message text', () => {
    render(<AIMessage {...defaultProps} />)
    expect(screen.getByText('Hello from AI')).toBeInTheDocument()
  })

  it('renders the timestamp', () => {
    render(<AIMessage {...defaultProps} />)
    expect(screen.getByText('9:00 AM')).toBeInTheDocument()
  })

  it('does not render the avatar by default', () => {
    render(<AIMessage {...defaultProps} />)
    expect(screen.queryByText('AI')).not.toBeInTheDocument()
  })

  it('renders the avatar when avatar prop is true', () => {
    render(<AIMessage {...defaultProps} avatar />)
    expect(screen.getByText('AI')).toBeInTheDocument()
  })
})
