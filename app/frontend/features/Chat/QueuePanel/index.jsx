import { useCallback, useMemo } from "react";
import { PanelShell } from "../PanelShell";
import { useCareApp, filterCustomersByBookings } from "../CareAppContext";
import { QueueList } from "./QueueList";
import { CheckinCard } from "@/features/Chat/Cashier/CheckinCard";

export function QueuePanel() {
  const {
    account,
    cashier,
    currency,
    perform,
    customers,
    services,
    providers,
    updateSession,
  } = useCareApp();

  const bookings = useMemo(
    () =>
      filterCustomersByBookings(
        customers,
        ["Upcoming", "In session"],
        (b, _c) => b,
      ),
    [customers],
  );

  const onCheckin = useCallback(
    (opening_cash_cents) => perform("checkin", { opening_cash_cents }),
    [perform],
  );

  const showCheckin = account && !cashier;

  return (
    <PanelShell
      title="Queue"
      count={bookings.size > 0 ? bookings.size : undefined}
    >
      {showCheckin && <CheckinCard currency={currency} onCheckin={onCheckin} />}
      {!showCheckin && (
        <QueueList
          bookings={bookings}
          services={services}
          providers={providers}
          updateSession={updateSession}
        />
      )}
    </PanelShell>
  );
}
