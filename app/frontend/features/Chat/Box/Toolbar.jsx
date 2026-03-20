import { BuildingStorefrontIcon, IdentificationIcon, ChartBarIcon } from "@heroicons/react/24/solid"

function QueueIcon({ className }) {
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
  )
}

export function Toolbar() {
  return (
    <div className="absolute bottom-full left-0 right-0 mb-2 flex items-center gap-2 rounded-2xl bg-white/20 dark:bg-zinc-800/20 backdrop-blur-xl px-2 py-2 border border-white/15 dark:border-zinc-600/20">
      <button
        type="button"
        title="Customer queue"
        className="flex size-12 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <QueueIcon className="size-6" />
      </button>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <button
        type="button"
        title="Cash register"
        className="flex size-12 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <BuildingStorefrontIcon className="size-6" />
      </button>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <button
        type="button"
        title="Service professional"
        className="flex size-12 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <IdentificationIcon className="size-6" />
      </button>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <button
        type="button"
        title="Analytics"
        className="flex size-12 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <ChartBarIcon className="size-6" />
      </button>
    </div>
  )
}
