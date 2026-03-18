import { render, screen } from '@testing-library/react'
import { UserMessage } from '../UserMessage'

describe('UserMessage', () => {
  const defaultProps = { text: 'Hello from user', time: '9:01 AM' }

  it('renders the message text', () => {
    render(<UserMessage {...defaultProps} />)
    expect(screen.getByText('Hello from user')).toBeInTheDocument()
  })

  it('renders the timestamp', () => {
    render(<UserMessage {...defaultProps} />)
    expect(screen.getByText('9:01 AM')).toBeInTheDocument()
  })

  it('does not render the avatar by default', () => {
    render(<UserMessage {...defaultProps} />)
    expect(screen.queryByText('JD')).not.toBeInTheDocument()
  })

  it('renders the avatar when avatar prop is true', () => {
    render(<UserMessage {...defaultProps} avatar />)
    expect(screen.getByText('JD')).toBeInTheDocument()
  })

  it('right-aligns the message', () => {
    const { container } = render(<UserMessage {...defaultProps} />)
    const wrapper = container.firstChild.firstChild
    expect(wrapper).toHaveClass('justify-end')
  })
})
