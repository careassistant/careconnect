import { useCallback, useMemo } from "react";
import { useNavigate } from "react-router-dom";
import { PanelShell } from "../PanelShell";
import { useCareApp, filterOrdersByStatus } from "../CareAppContext";
import { OrderList } from "./OrderList";

export function OrdersPanel() {
  const navigate = useNavigate();
  const { orders } = useCareApp();

  const checkingOut = useMemo(
    () => filterOrdersByStatus(orders, "checking_out"),
    [orders],
  );

  const handleCheckout = useCallback(
    (ids) => {
      const idList = Array.from(ids);
      if (idList.length === 0) return;
      navigate(`/checkout/${idList.join(",")}`);
    },
    [navigate],
  );

  return (
    <PanelShell
      title="Register"
      count={checkingOut.size > 0 ? checkingOut.size : undefined}
    >
      <OrderList orders={checkingOut} onCheckout={handleCheckout} />
    </PanelShell>
  );
}
