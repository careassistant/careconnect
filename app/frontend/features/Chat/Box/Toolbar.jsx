import { IdentificationIcon, ChartBarIcon } from "@heroicons/react/24/solid"
import { CashRegisterIcon } from "./CashRegisterIcon"
import { QueueIcon } from "./QueueIcon"

export function Toolbar() {
  return (
    <div className="absolute bottom-full left-0 right-0 mb-2 flex items-center gap-4 rounded-2xl bg-white/20 dark:bg-zinc-800/20 backdrop-blur-xl px-2 py-2 border border-white/15 dark:border-zinc-600/20">
      <button
        type="button"
        title="Customer queue"
        className="flex size-16 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <QueueIcon className="size-12" />
      </button>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <button
        type="button"
        title="Cash register"
        className="flex size-16 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <CashRegisterIcon className="size-12" />
      </button>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <button
        type="button"
        title="Service professional"
        className="flex size-16 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <IdentificationIcon className="size-12" />
      </button>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <button
        type="button"
        title="Analytics"
        className="flex size-16 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <ChartBarIcon className="size-12" />
      </button>
    </div>
  )
}
