export function Toolbar() {
  return (
    <div className="absolute bottom-full left-0 right-0 mb-2 flex items-center gap-2 rounded-2xl bg-white/20 dark:bg-zinc-800/20 backdrop-blur-xl px-2 py-2 border border-white/15 dark:border-zinc-600/20">
      <button
        type="button"
        title="Attach file"
        className="flex size-12 items-center justify-center rounded-xl text-zinc-500 dark:text-zinc-300 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <svg viewBox="0 0 20 20" fill="currentColor" className="size-6">
          <path fillRule="evenodd" d="M15.621 4.379a3 3 0 0 0-4.242 0l-7 7a3 3 0 0 0 4.241 4.243h.001l.497-.5a.75.75 0 0 1 1.064 1.057l-.498.501a4.5 4.5 0 0 1-6.364-6.364l7-7a4.5 4.5 0 0 1 6.368 6.36l-3.455 3.553A2.625 2.625 0 1 1 9.52 9.52l3.45-3.451a.75.75 0 1 1 1.061 1.06l-3.45 3.451a1.125 1.125 0 0 0 1.587 1.595l3.454-3.553a3 3 0 0 0 0-4.242Z" clipRule="evenodd" />
        </svg>
      </button>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <button
        type="button"
        title="Insert emoji"
        className="flex size-12 items-center justify-center rounded-xl text-zinc-500 dark:text-zinc-300 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <svg viewBox="0 0 20 20" fill="currentColor" className="size-6">
          <path fillRule="evenodd" d="M10 18a8 8 0 1 0 0-16 8 8 0 0 0 0 16Zm3.536-4.464a.75.75 0 1 0-1.061-1.061 3.5 3.5 0 0 1-4.95 0 .75.75 0 0 0-1.06 1.06 5 5 0 0 0 7.07 0ZM9 8.5c0 .828-.448 1.5-1 1.5s-1-.672-1-1.5S7.448 7 8 7s1 .672 1 1.5Zm3 1.5c.552 0 1-.672 1-1.5S12.552 7 12 7s-1 .672-1 1.5.448 1.5 1 1.5Z" clipRule="evenodd" />
        </svg>
      </button>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <button
        type="button"
        title="Voice input"
        className="flex size-12 items-center justify-center rounded-xl text-zinc-500 dark:text-zinc-300 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <svg viewBox="0 0 20 20" fill="currentColor" className="size-6">
          <path d="M7 4a3 3 0 0 1 6 0v6a3 3 0 1 1-6 0V4Z" />
          <path d="M5.5 9.643a.75.75 0 0 0-1.5 0V10c0 3.06 2.29 5.585 5.25 5.954V17.5h-1.5a.75.75 0 0 0 0 1.5h4.5a.75.75 0 0 0 0-1.5h-1.5v-1.546A6.001 6.001 0 0 0 16 10v-.357a.75.75 0 0 0-1.5 0V10a4.5 4.5 0 0 1-9 0v-.357Z" />
        </svg>
      </button>
    </div>
  )
}
