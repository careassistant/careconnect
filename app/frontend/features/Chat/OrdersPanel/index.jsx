import { useCallback, useMemo } from "react";
import { useNavigate } from "react-router-dom";
import { PanelShell } from "../PanelShell";
import { useCareApp, filterOrdersByStatus } from "../CareAppContext";
import { OrderList } from "./OrderList";
import { CheckinCard } from "@/features/Chat/Cashier/CheckinCard";

export function OrdersPanel() {
  const navigate = useNavigate();
  const { account, cashier, currency, perform, orders } = useCareApp();

  const checkingOut = useMemo(
    () => filterOrdersByStatus(orders, "checking_out"),
    [orders],
  );

  const onCheckin = useCallback(
    (opening_cash_cents) => perform("checkin", { opening_cash_cents }),
    [perform],
  );

  const handleCheckout = useCallback(
    (ids) => {
      const idList = Array.from(ids);
      if (idList.length === 0) return;
      navigate(`/checkout/${idList.join(",")}`);
    },
    [navigate],
  );

  const showCheckin = account && !cashier;

  return (
    <PanelShell
      title="Register"
      count={checkingOut.size > 0 ? checkingOut.size : undefined}
    >
      {showCheckin && (
        <CheckinCard currency={currency} onCheckin={onCheckin} />
      )}

      {!showCheckin && (
        <OrderList orders={checkingOut} onCheckout={handleCheckout} />
      )}
    </PanelShell>
  );
}
