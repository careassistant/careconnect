import { useRef } from "react"

const WARN_MINUTES = 15
const URGENT_MINUTES = 30

function formatTime(isoString) {
  if (!isoString) return null
  return new Intl.DateTimeFormat("en-US", {
    hour: "numeric",
    minute: "2-digit",
    hour12: true,
  }).format(new Date(isoString))
}

function waitingMinutes(isoString) {
  if (!isoString) return 0
  return Math.floor((Date.now() - new Date(isoString).getTime()) / 60000)
}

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

function BookingRow({ booking }) {
  const isInSession = booking["Queue status"] === "In session"
  const waitingSince = booking["Waiting since"]
  const inSessionSince = booking["In Session since"]
  const proName = booking["Pro full name"]
  const mins = isInSession ? 0 : waitingMinutes(waitingSince)
  const isWarning = !isInSession && mins >= WARN_MINUTES && mins < URGENT_MINUTES
  const isUrgent = !isInSession && mins >= URGENT_MINUTES

  return (
    <div className={`px-4 py-2.5 flex items-start gap-3 border-b border-zinc-100/60 dark:border-zinc-700/40 last:border-0 ${isUrgent ? "bg-red-50/60 dark:bg-red-900/10" : isWarning ? "bg-amber-50/50 dark:bg-amber-900/10" : ""}`}>
      <span className={`flex-shrink-0 mt-[7px] size-2 rounded-full ${isInSession ? "bg-teal-500" : isUrgent ? "bg-red-400" : isWarning ? "bg-amber-400" : "bg-zinc-300 dark:bg-zinc-600"}`} />

      <div className="flex-1 min-w-0">
        <div className="flex items-center gap-2">
          <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
            {booking["Customer full name"]}
          </span>
          <span className="flex-shrink-0 text-xs text-zinc-400 dark:text-zinc-500">
            {booking["Customer code"]}
          </span>
          {(isWarning || isUrgent) && (
            <span className={`flex-shrink-0 text-[10px] font-bold px-1.5 py-0.5 rounded-full ${isUrgent ? "bg-red-100 text-red-600 dark:bg-red-900/40 dark:text-red-400" : "bg-amber-100 text-amber-600 dark:bg-amber-900/40 dark:text-amber-400"}`}>
              {mins}m
            </span>
          )}
        </div>

        <span className="block text-xs text-zinc-500 dark:text-zinc-400 truncate mt-0.5">
          {booking["Service"]}
        </span>

        <div className="flex items-center gap-1.5 mt-0.5">
          {proName && (
            <>
              <span className="text-xs text-zinc-400 dark:text-zinc-500 truncate">{proName}</span>
              <span className="text-zinc-300 dark:text-zinc-600">·</span>
            </>
          )}
          <span className={`text-[11px] ${isInSession ? "text-teal-500 dark:text-teal-400" : isUrgent ? "text-red-500 dark:text-red-400 font-medium" : isWarning ? "text-amber-500 dark:text-amber-400 font-medium" : "text-zinc-400 dark:text-zinc-500"}`}>
            {isInSession
              ? inSessionSince ? `Since ${formatTime(inSessionSince)}` : "In session"
              : waitingSince ? `Waiting since ${formatTime(waitingSince)}` : "Upcoming"}
          </span>
        </div>
      </div>

      <span className="flex-shrink-0 text-xs text-zinc-300 dark:text-zinc-600 mt-0.5">
        #{booking["Position #"]}
      </span>
    </div>
  )
}

export function QueuedCustomersDropup({ bookings }) {
  const inSession = bookings.filter(b => b["Queue status"] === "In session")
  const upcoming = bookings.filter(b => b["Queue status"] === "Upcoming")
  const inSessionRef = useRef(null)
  const upcomingRef = useRef(null)

  function scrollTo(ref) {
    ref.current?.scrollIntoView({ behavior: "smooth", block: "start" })
  }

  return (
    <div className="absolute bottom-full left-0 mb-[20px] min-w-[360px] rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 shadow-xl overflow-hidden">
      <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between">
        <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">Queue</span>
        <span className="text-xs font-bold text-teal-500">{bookings.size}</span>
      </div>

      <div className="max-h-64 overflow-y-auto">
        {upcoming.size > 0 && (
          <>
            <div ref={upcomingRef}>
              <SectionHeader label="Upcoming" count={upcoming.size} />
            </div>
            {upcoming.toArray().map((b, i) => (
              <BookingRow key={b["Queue ID"] ?? i} booking={b} />
            ))}
          </>
        )}
        {inSession.size > 0 && (
          <>
            <div ref={inSessionRef}>
              <SectionHeader label="In session" count={inSession.size} />
            </div>
            {inSession.toArray().map((b, i) => (
              <BookingRow key={b["Queue ID"] ?? i} booking={b} />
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
          onClick={() => scrollTo(upcomingRef)}
          className="flex items-center gap-1.5 text-xs text-zinc-500 dark:text-zinc-400 hover:text-zinc-800 dark:hover:text-zinc-200 transition"
        >
          <span className="size-2 rounded-full bg-zinc-300 dark:bg-zinc-600 inline-block" />
          <span className="font-semibold text-zinc-600 dark:text-zinc-300">{upcoming.size}</span>
          upcoming
        </button>
      </div>
    </div>
  )
}
