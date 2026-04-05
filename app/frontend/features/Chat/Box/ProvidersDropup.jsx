import { useRef } from "react"
import { formatTime } from "./timeUtils"

function SectionHeader({ label, count }) {
  return (
    <div className="px-4 py-1.5 flex items-center gap-2 bg-zinc-50/80 dark:bg-zinc-900/40 border-b border-zinc-200/60 dark:border-zinc-700/60">
      <span className="text-[10px] font-semibold uppercase tracking-wider text-zinc-400 dark:text-zinc-500">
        {label}
      </span>
      <span className="text-[10px] font-bold text-zinc-400 dark:text-zinc-500">{count}</span>
    </div>
  )
}

function ProviderRow({ provider }) {
  const isInSession = provider.availability === "busy"
  const queue = provider.in_progress_queue

  return (
    <div className="px-4 py-2.5 flex items-start gap-3 border-b border-zinc-100/60 dark:border-zinc-700/40 last:border-0">
      <span className={`flex-shrink-0 mt-[7px] size-2 rounded-full ${isInSession ? "bg-teal-500" : "bg-green-400"}`} />

      <div className="flex-1 min-w-0">
        <div className="flex items-center gap-2">
          <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
            {provider.name}
          </span>
          <span className="flex-shrink-0 text-xs text-zinc-400 dark:text-zinc-500">
            {provider.code}
          </span>
        </div>

        {isInSession && queue ? (
          <>
            <span className="block text-xs text-zinc-500 dark:text-zinc-400 truncate mt-0.5">
              {queue["Customer full name"]}
              <span className="text-zinc-300 dark:text-zinc-600 mx-1">·</span>
              {queue["Service"]}
            </span>
            <span className="block text-[11px] text-teal-500 dark:text-teal-400 mt-0.5">
              {queue["In Session since"] ? `Since ${formatTime(queue["In Session since"])}` : "In session"}
            </span>
          </>
        ) : (
          <span className="block text-[11px] text-green-500 dark:text-green-400 mt-0.5">
            Available
          </span>
        )}
      </div>

      {isInSession && queue && (
        <span className="flex-shrink-0 text-xs text-zinc-300 dark:text-zinc-600 mt-0.5">
          #{queue["Position #"]}
        </span>
      )}
    </div>
  )
}

export function ProvidersDropup({ providers }) {
  const inSession = providers.filter(p => p.availability === "busy")
  const available = providers.filter(p => p.availability === "available")
  const inSessionRef = useRef(null)
  const availableRef = useRef(null)

  function scrollTo(ref) {
    ref.current?.scrollIntoView({ behavior: "smooth", block: "start" })
  }

  return (
    <div className="absolute bottom-full left-0 mb-[20px] min-w-[320px] rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 shadow-xl overflow-hidden">
      <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between">
        <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">Providers</span>
        <span className="text-xs font-bold text-teal-500">{providers.size}</span>
      </div>

      <div className="max-h-64 overflow-y-auto">
        {inSession.size > 0 && (
          <>
            <div ref={inSessionRef}>
              <SectionHeader label="In session" count={inSession.size} />
            </div>
            {inSession.toArray().map((p, i) => (
              <ProviderRow key={p.code ?? i} provider={p} />
            ))}
          </>
        )}
        {available.size > 0 && (
          <>
            <div ref={availableRef}>
              <SectionHeader label="Available" count={available.size} />
            </div>
            {available.toArray().map((p, i) => (
              <ProviderRow key={p.code ?? i} provider={p} />
            ))}
          </>
        )}
      </div>

      <div className="px-4 py-2 border-t border-zinc-200/60 dark:border-zinc-700/60 flex items-center gap-4">
        <button
          type="button"
          onClick={() => scrollTo(inSessionRef)}
          className="flex items-center gap-1.5 text-xs text-zinc-500 dark:text-zinc-400 hover:text-teal-600 dark:hover:text-teal-400 transition"
        >
          <span className="size-2 rounded-full bg-teal-500 inline-block" />
          <span className="font-semibold text-teal-600 dark:text-teal-400">{inSession.size}</span>
          in session
        </button>
        <button
          type="button"
          onClick={() => scrollTo(availableRef)}
          className="flex items-center gap-1.5 text-xs text-zinc-500 dark:text-zinc-400 hover:text-zinc-800 dark:hover:text-zinc-200 transition"
        >
          <span className="size-2 rounded-full bg-green-400 inline-block" />
          <span className="font-semibold text-zinc-600 dark:text-zinc-300">{available.size}</span>
          available
        </button>
      </div>
    </div>
  )
}
