export function QueueIcon({ className }) {
  return (
    <svg viewBox="0 0 24 24" fill="currentColor" className={className}>
      {/* Back user (left, smallest) */}
      <circle cx="4.5" cy="8" r="2" opacity="0.45" />
      <path d="M1.5 17.5a3 3 0 0 1 6 0v.5h-6v-.5Z" opacity="0.45" />
      {/* Middle user */}
      <circle cx="10" cy="7" r="2.5" opacity="0.7" />
      <path d="M6.25 17.5a3.75 3.75 0 0 1 7.5 0v.5h-7.5v-.5Z" opacity="0.7" />
      {/* Front user (right, largest) */}
      <circle cx="16.5" cy="6" r="3" />
      <path d="M12 17.5a4.5 4.5 0 0 1 9 0v.5h-9v-.5Z" />
    </svg>
  );
}
