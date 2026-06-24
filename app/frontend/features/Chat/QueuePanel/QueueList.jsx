import { useState } from "react";
import { SectionHeader } from "./SectionHeader";
import { BookingRow } from "./BookingRow";
import { StartSessionSheet } from "./StartSessionSheet";
import { UNASSIGNED } from "./queueDnd";
import {
  Dialog,
  DialogTitle,
  DialogDescription,
  DialogActions,
} from "@/components/catalyst/dialog";
import { Button } from "@/components/catalyst/button";

export function QueueList({ bookings, services, providers, updateSession }) {
  const [busyIds, setBusyIds] = useState(() => new Set());
  const [pickerBooking, setPickerBooking] = useState(null);
  const [pickerCanStart, setPickerCanStart] = useState(true);
  const [finishBooking, setFinishBooking] = useState(null);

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

  const onStart = (booking) => {
    setPickerBooking(booking);
    setPickerCanStart(true);
  };
  const onTransfer = (booking) => {
    setPickerBooking({ ...booking, pro_code: null });
    setPickerCanStart(false);
  };

  const executeTransfer = (providerCode) =>
    runAction(pickerBooking.queue_id, {
      op: "transfer",
      customer_code: pickerBooking.customer_code,
      provider_code: providerCode,
    });

  const confirmStart = (serviceCodes, providerCode) => {
    const booking = pickerBooking;
    setPickerBooking(null);
    runAction(booking.queue_id, {
      op: "start",
      provider_code: providerCode,
      service_codes: serviceCodes,
    });
  };

  const onCancel = (booking) =>
    runAction(booking.queue_id, {
      op: "cancel",
      customer_code: booking.customer_code,
    });

  const onFinish = (booking) => setFinishBooking(booking);

  const byPro = bookings
    .sortBy(
      (b) =>
        (b.queue_status === "In session" ? 0 : 1) * 10000 +
        (b.position ?? 9999),
    )
    .groupBy((b) => b.pro_code ?? UNASSIGNED)
    .sortBy((proBookings, key) =>
      key === UNASSIGNED
        ? ""
        : (proBookings.first()?.pro_full_name ?? "").toLowerCase(),
    );

  return (
    <div>
      <div>
        {byPro.entrySeq().map(([proCode, proBookings]) => {
          const label = proBookings.first()?.pro_full_name || "Unassigned";
          const rows = proBookings.toArray();
          const firstUpcomingIdx = rows.findIndex(
            (b) => b.queue_status !== "In session",
          );
          return (
            <div key={proCode}>
              <SectionHeader label={label} count={proBookings.size} />
              {rows.map((b, i) => (
                <BookingRow
                  key={b.queue_id ?? i}
                  booking={b}
                  canStart={i === firstUpcomingIdx}
                  busy={busyIds.has(b.queue_id)}
                  onStart={onStart}
                  onCancel={onCancel}
                  onTransfer={i !== firstUpcomingIdx ? onTransfer : undefined}
                  onFinish={onFinish}
                />
              ))}
            </div>
          );
        })}
      </div>

      {pickerBooking && (
        <StartSessionSheet
          booking={pickerBooking}
          services={services?.toArray ? services.toArray() : (services ?? [])}
          providers={
            providers?.toArray ? providers.toArray() : (providers ?? [])
          }
          canStart={pickerCanStart}
          onTransfer={executeTransfer}
          onConfirm={confirmStart}
          onDismiss={() => setPickerBooking(null)}
        />
      )}

      {finishBooking && (
        <Dialog open onClose={() => setFinishBooking(null)} size="sm">
          <DialogTitle>Finish session?</DialogTitle>
          <DialogDescription>
            End the session for{" "}
            <strong>{finishBooking.customer_full_name}</strong>?
          </DialogDescription>
          <DialogActions>
            <Button plain onClick={() => setFinishBooking(null)}>
              Cancel
            </Button>
            <Button
              color="teal"
              onClick={() => {
                const b = finishBooking;
                setFinishBooking(null);
                runAction(b.queue_id, { op: "finish" });
              }}
            >
              Finish
            </Button>
          </DialogActions>
        </Dialog>
      )}
    </div>
  );
}
