import { useState } from "react";
import dayjs from "dayjs";

const PALETTE = ["#6ee7b7", "#93c5fd", "#fca5a5", "#fcd34d", "#c4b5fd", "#67e8f9"];
const FALLBACK_COLOR = "#a1a1aa";

export function colorForProvider(proCode) {
  if (!proCode) return FALLBACK_COLOR;
  let hash = 0;
  for (let i = 0; i < proCode.length; i += 1) {
    hash = (hash * 31 + proCode.charCodeAt(i)) >>> 0;
  }
  return PALETTE[hash % PALETTE.length];
}

export function AgendaRow({ booking }) {
  const [expanded, setExpanded] = useState(false);
  const durationMinutes = Math.round(
    (new Date(booking.ends_at).getTime() - new Date(booking.starts_at).getTime()) / 60000,
  );

  return (
    <button
      type="button"
      onClick={() => setExpanded((v) => !v)}
      aria-expanded={expanded}
      className="flex w-full flex-col gap-1 border-b px-4 py-2 text-left last:border-0"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <div className="flex items-center gap-2 text-sm">
        <span
          className="size-2 flex-shrink-0 rounded-full"
          style={{ background: colorForProvider(booking.pro_code) }}
          aria-hidden="true"
        />
        <span className="w-16 flex-shrink-0 text-zinc-500 dark:text-zinc-400">
          {dayjs(booking.starts_at).format("h:mm A")}
        </span>
        <span className="truncate font-medium text-zinc-800 dark:text-zinc-100">
          {booking.customer_full_name}
        </span>
      </div>
      {expanded && (
        <div className="pl-8 text-xs text-zinc-500 dark:text-zinc-400">
          <div>{booking.pro_full_name}</div>
          <div>{booking.service}</div>
          <div>{durationMinutes} min · #{booking.event_id}</div>
        </div>
      )}
    </button>
  );
}
