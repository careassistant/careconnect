import { useState, useEffect, useRef } from "react"

export function CancelOrderModal({ order, onConfirm, onDismiss }) {
  const [input, setInput]   = useState("")
  const [reason, setReason] = useState("Cancelled at checkout")
  const inputRef = useRef(null)
  const matches = input === order.receipt_number

  useEffect(() => {
    const t = setTimeout(() => inputRef.current?.focus(), 50)
    return () => clearTimeout(t)
  }, [])

  return (
    <div className="absolute inset-0 z-10 flex items-center justify-center bg-black/40 backdrop-blur-sm">
      <div className="mx-4 w-full max-w-xs rounded-xl bg-white dark:bg-zinc-800 shadow-xl border border-zinc-200/60 dark:border-zinc-700/60 p-5 flex flex-col gap-4">
        <div className="flex flex-col gap-1">
          <p className="text-sm font-semibold text-zinc-800 dark:text-zinc-100">Cancel order?</p>
          <p className="text-xs text-zinc-500 dark:text-zinc-400">
            Removing the last item will cancel&nbsp;
            <br />
            <span className="font-medium text-zinc-700 dark:text-zinc-300">{order.receipt_number}</span>.
            <br />
            This cannot be undone.
          </p>
        </div>

        <div className="flex flex-col gap-1.5">
          <label className="text-xs text-zinc-500 dark:text-zinc-400">
            Reason
          </label>
          <input
            type="text"
            value={reason}
            onChange={e => setReason(e.target.value)}
            className="w-full rounded-lg px-3 py-1.5 text-sm bg-zinc-100 dark:bg-zinc-700/60 text-zinc-800 dark:text-zinc-100 placeholder-zinc-400 outline-none transition border border-transparent focus:border-zinc-300 dark:focus:border-zinc-600"
          />
        </div>

        <div className="flex flex-col gap-1.5">
          <label className="text-xs text-zinc-500 dark:text-zinc-400">
            Type the receipt number to confirm
          </label>
          <input
            ref={inputRef}
            type="text"
            value={input}
            onChange={e => setInput(e.target.value)}
            placeholder={order.receipt_number}
            className={`w-full rounded-lg px-3 py-1.5 text-sm bg-zinc-100 dark:bg-zinc-700/60 text-zinc-800 dark:text-zinc-100 placeholder-zinc-400 outline-none transition border ${
              matches
                ? "border-teal-400 dark:border-teal-500"
                : "border-transparent focus:border-zinc-300 dark:focus:border-zinc-600"
            }`}
          />
        </div>

        <div className="flex justify-between gap-2">
          <button
            type="button"
            onClick={onDismiss}
            className="px-3 py-1.5 rounded-lg text-xs font-medium text-zinc-500 dark:text-zinc-400 hover:text-zinc-700 dark:hover:text-zinc-200 transition"
          >
            Dismiss
          </button>
          <button
            type="button"
            onClick={() => onConfirm({ reason })}
            disabled={!matches}
            className="px-3 py-1.5 rounded-lg text-xs font-semibold bg-red-500 text-white hover:bg-red-600 disabled:opacity-40 disabled:cursor-not-allowed transition"
          >
            Cancel order
          </button>
        </div>
      </div>
    </div>
  )
}
