import dayjs from "dayjs";
import { getRange, isBookingVisible } from "./dateRange";
import { AgendaRow } from "./AgendaRow";

export function BookingAgenda({ bookings, viewMode, currentDate }) {
  const [start, end] = getRange(viewMode, currentDate);

  const visible = bookings
    .filter(isBookingVisible)
    .filter((b) => {
      const startsAt = dayjs(b.starts_at);
      return !startsAt.isBefore(start) && !startsAt.isAfter(end);
    })
    .sortBy((b) => new Date(b.starts_at).getTime());

  if (visible.size === 0) {
    return (
      <div
        className="flex h-full items-center justify-center py-12 text-center text-sm"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        No bookings scheduled
      </div>
    );
  }

  const byDay = visible.groupBy((b) => dayjs(b.starts_at).format("YYYY-MM-DD"));

  return (
    <div>
      {byDay.entrySeq().map(([dateKey, dayBookings]) => (
        <div key={dateKey}>
          <div
            className="px-4 py-1.5 text-xs font-semibold"
            style={{ color: "var(--cc-panel-header-text)" }}
          >
            {dayjs(dateKey).format("ddd, MMM D")}
          </div>
          {dayBookings.toArray().map((b) => (
            <AgendaRow key={b.event_id} booking={b} />
          ))}
        </div>
      ))}
    </div>
  );
}
