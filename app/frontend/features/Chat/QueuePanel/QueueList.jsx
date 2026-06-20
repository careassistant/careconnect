import { useState } from "react";
import { DndContext, useDroppable } from "@dnd-kit/core";
import { SectionHeader } from "./SectionHeader";
import { BookingRow } from "./BookingRow";
import { ServicePickerSheet } from "./ServicePickerSheet";
import { UNASSIGNED, resolveDrop } from "./queueDnd";

function DroppableGroup({ groupKey, children }) {
  const { setNodeRef, isOver } = useDroppable({ id: groupKey });
  return (
    <div
      ref={setNodeRef}
      className={isOver ? "bg-[var(--cc-accent)]/5" : undefined}
    >
      {children}
    </div>
  );
}

export function QueueList({ bookings, services, updateSession }) {
  const [busyIds, setBusyIds] = useState(() => new Set());
  const [pickerBooking, setPickerBooking] = useState(null);

  if (bookings.size === 0) {
    return (
      <div
        className="flex h-full items-center justify-center py-12 text-sm"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        No one in queue
      </div>
    );
  }

  const runAction = async (queueId, body) => {
    if (!updateSession) return;
    setBusyIds((prev) => new Set(prev).add(queueId));
    try {
      await updateSession(queueId, body);
    } catch {
      // The list self-heals from the next broadcast; a failed action simply
      // leaves the row where it was.
    } finally {
      setBusyIds((prev) => {
        const next = new Set(prev);
        next.delete(queueId);
        return next;
      });
    }
  };

  const onStart = (booking) => setPickerBooking(booking);

  const confirmStart = (serviceCodes) => {
    const booking = pickerBooking;
    setPickerBooking(null);
    runAction(booking.queue_id, {
      op: "start",
      provider_code: booking.pro_code,
      service_codes: serviceCodes,
    });
  };

  const onCancel = (booking) =>
    runAction(booking.queue_id, {
      op: "cancel",
      customer_code: booking.customer_code,
    });

  const onDragEnd = ({ active, over }) => {
    if (!over) return;
    const payload = resolveDrop(active?.data?.current?.booking, over.id);
    if (!payload) return;
    runAction(payload.queueId, {
      op: "transfer",
      customer_code: payload.customer_code,
      provider_code: payload.provider_code,
    });
  };

  const byPro = bookings
    .groupBy((b) => b.pro_code ?? UNASSIGNED)
    .sortBy((proBookings, key) =>
      key === UNASSIGNED
        ? ""
        : (proBookings.first()?.pro_full_name ?? "").toLowerCase(),
    );

  return (
    <DndContext onDragEnd={onDragEnd}>
      <div>
        {byPro.entrySeq().map(([proCode, proBookings]) => {
          const label = proBookings.first()?.pro_full_name || "Unassigned";
          const rows = proBookings.toArray();
          const firstUpcomingIdx = rows.findIndex(
            (b) => b.queue_status !== "In session",
          );
          return (
            <DroppableGroup key={proCode} groupKey={proCode}>
              <SectionHeader label={label} count={proBookings.size} />
              {rows.map((b, i) => (
                <BookingRow
                  key={b.queue_id ?? i}
                  booking={b}
                  canStart={
                    proCode !== UNASSIGNED &&
                    i === firstUpcomingIdx &&
                    !!b.pro_full_name
                  }
                  busy={busyIds.has(b.queue_id)}
                  onStart={onStart}
                  onCancel={onCancel}
                />
              ))}
            </DroppableGroup>
          );
        })}
      </div>

      {pickerBooking && (
        <ServicePickerSheet
          services={services?.toArray ? services.toArray() : (services ?? [])}
          customerName={pickerBooking.customer_full_name}
          onConfirm={confirmStart}
          onDismiss={() => setPickerBooking(null)}
        />
      )}
    </DndContext>
  );
}
