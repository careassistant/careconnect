import { useMemo } from "react";
import { PanelShell } from "../PanelShell";
import { useCareApp, filterCustomersByBookings } from "../CareAppContext";
import { QueueList } from "./QueueList";

export function QueuePanel() {
  const { customers } = useCareApp();

  const bookings = useMemo(
    () =>
      filterCustomersByBookings(
        customers,
        ["Upcoming", "In session"],
        (b, _c) => b,
      ),
    [customers],
  );

  return (
    <PanelShell
      title="Queue"
      count={bookings.size > 0 ? bookings.size : undefined}
    >
      <QueueList bookings={bookings} />
    </PanelShell>
  );
}
