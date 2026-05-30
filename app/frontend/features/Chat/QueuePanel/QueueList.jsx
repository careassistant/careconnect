import { SectionHeader } from "./SectionHeader";
import { BookingRow } from "./BookingRow";

export function QueueList({ bookings }) {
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

  const byPro = bookings
    .groupBy((b) => b.pro_code ?? "__unassigned__")
    .sortBy((proBookings, key) =>
      key === "__unassigned__"
        ? ""
        : (proBookings.first()?.pro_full_name ?? "").toLowerCase(),
    );

  return (
    <div>
      {byPro.entrySeq().map(([proCode, proBookings]) => {
        const label = proBookings.first()?.pro_full_name || "Unassigned";
        return (
          <div key={proCode}>
            <SectionHeader label={label} count={proBookings.size} />
            {proBookings.toArray().map((b, i) => (
              <BookingRow key={b.queue_id ?? i} booking={b} />
            ))}
          </div>
        );
      })}
    </div>
  );
}
