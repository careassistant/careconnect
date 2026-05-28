import { formatTime, formatDuration } from "../Box/timeUtils";

const WARN_MINUTES = 15;
const URGENT_MINUTES = 30;

function waitingMinutes(isoString) {
  if (!isoString) return 0;
  return Math.floor((Date.now() - new Date(isoString).getTime()) / 60000);
}

function SectionHeader({ label, count }) {
  return (
    <div
      className="px-4 py-1.5 flex items-center gap-2 border-b"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <span
        className="text-[10px] font-semibold uppercase tracking-wider"
        style={{ color: "var(--cc-panel-header-text)" }}
      >
        {label}
      </span>
      <span
        className="text-[10px] font-bold"
        style={{ color: "var(--cc-panel-header-text)" }}
      >
        {count}
      </span>
    </div>
  );
}

function BookingRow({ booking }) {
  const isInSession = booking.queue_status === "In session";
  const waitingSince = booking.waiting_since;
  const inSessionSince = booking.in_session_since;
  const proName = booking.pro_full_name;
  const mins = isInSession ? 0 : waitingMinutes(waitingSince);
  const isWarning =
    !isInSession && mins >= WARN_MINUTES && mins < URGENT_MINUTES;
  const isUrgent = !isInSession && mins >= URGENT_MINUTES;

  return (
    <div
      className={`px-4 py-2.5 flex items-start gap-3 border-b last:border-0 ${isUrgent ? "bg-red-50/60 dark:bg-red-900/10" : isWarning ? "bg-amber-50/50 dark:bg-amber-900/10" : ""}`}
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <span
        className={`flex-shrink-0 mt-[7px] size-2 rounded-full ${isInSession ? "bg-teal-500" : isUrgent ? "bg-red-400" : isWarning ? "bg-amber-400" : "bg-zinc-300 dark:bg-zinc-600"}`}
      />

      <div className="flex-1 min-w-0">
        <div className="flex items-center gap-2">
          <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
            {booking.customer_full_name}
          </span>
          <span className="flex-shrink-0 text-xs text-zinc-400 dark:text-zinc-500">
            #{booking.customer_code}
          </span>
          {(isWarning || isUrgent) && (
            <span
              className={`flex-shrink-0 text-[10px] font-bold px-1.5 py-0.5 rounded-full ${isUrgent ? "bg-red-100 text-red-600 dark:bg-red-900/40 dark:text-red-400" : "bg-amber-100 text-amber-600 dark:bg-amber-900/40 dark:text-amber-400"}`}
            >
              {formatDuration(mins)}
            </span>
          )}
        </div>

        <span className="block text-xs text-zinc-500 dark:text-zinc-400 truncate mt-0.5">
          {booking.service}
          <span className="flex-shrink-0 text-xs text-zinc-400 dark:text-zinc-500 ml-1">
            #{booking.queue_id}
          </span>
        </span>

        <div className="flex items-center gap-1.5 mt-0.5">
          {proName && (
            <>
              <span className="text-xs text-zinc-400 dark:text-zinc-500 truncate">
                {proName}
              </span>
              <span className="text-zinc-300 dark:text-zinc-600">·</span>
            </>
          )}
          <span
            className={`text-[11px] ${isInSession ? "text-teal-500 dark:text-teal-400" : isUrgent ? "text-red-500 dark:text-red-400 font-medium" : isWarning ? "text-amber-500 dark:text-amber-400 font-medium" : "text-zinc-400 dark:text-zinc-500"}`}
          >
            {isInSession
              ? inSessionSince
                ? `Since ${formatTime(inSessionSince)}`
                : "In session"
              : waitingSince
                ? `Waiting since ${formatTime(waitingSince)}`
                : "Upcoming"}
          </span>
        </div>
      </div>

      <span className="flex-shrink-0 text-xs text-zinc-300 dark:text-zinc-600 mt-0.5">
        #{booking.position}
      </span>
    </div>
  );
}

export function QueueList({ bookings }) {
  const inSession = bookings.filter((b) => b.queue_status === "In session");
  const upcoming = bookings.filter((b) => b.queue_status === "Upcoming");

  if (bookings.size === 0) {
    return (
      <div
        className="flex items-center justify-center h-full py-12 text-sm"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        No one in queue
      </div>
    );
  }

  return (
    <div>
      {upcoming.size > 0 && (
        <>
          <SectionHeader label="Upcoming" count={upcoming.size} />
          {upcoming.toArray().map((b, i) => (
            <BookingRow key={b.queue_id ?? i} booking={b} />
          ))}
        </>
      )}
      {inSession.size > 0 && (
        <>
          <SectionHeader label="In session" count={inSession.size} />
          {inSession.toArray().map((b, i) => (
            <BookingRow key={b.queue_id ?? i} booking={b} />
          ))}
        </>
      )}
    </div>
  );
}
