import { useCallback, useMemo } from "react";
import { PanelShell } from "../PanelShell";
import { useCareApp, filterCustomersByBookings } from "../CareAppContext";
import { QueueList } from "./QueueList";
import { CheckinCard } from "@/features/Chat/Cashier/CheckinCard";
import { Button } from "@/components/catalyst/button";

function AddToQueue() {
  const { setChatInput } = useCareApp();

  return (
    <div
      className="px-4 py-3 border-t"
      style={{ borderColor: "var(--cc-panel-divider)" }}
    >
      <Button
        className="w-full bg-[var(--cc-accent)] text-[var(--cc-accent-text)] hover:bg-[var(--cc-accent-hover)]"
        onClick={(e) => {
          e.preventDefault();
          setChatInput('queue customer ');
        }}
      >
        Queue Customer
      </Button>
    </div>
  )
}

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
      footer={<AddToQueue />}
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
