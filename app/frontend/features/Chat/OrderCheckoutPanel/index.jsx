import { useState, useEffect, useMemo } from "react";
import { useParams, useNavigate } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { useCareApp, updateCollection } from "../CareAppContext";
import { formatMoney } from "../moneyUtils";
import { OrderRow } from "./OrderRow";
import { CancelOrderModal } from "./CancelOrderModal";
import { PanelShell } from "../PanelShell";
import { Button } from "@/components/catalyst/button";

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

async function fetchOrders(ids) {
  const res = await fetch(`/api/orders?ids=${encodeURIComponent(ids)}`, {
    headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
    credentials: "same-origin",
  });
  if (!res.ok) throw new Error(`Failed to load orders: ${res.status}`);
  return res.json();
}

async function cancelOrder({ orderId, reason }) {
  const res = await fetch(`/api/orders/${orderId}`, {
    method: "DELETE",
    headers: {
      "Content-Type": "application/json",
      Accept: "application/json",
      "X-CSRF-Token": csrfToken(),
    },
    credentials: "same-origin",
    body: JSON.stringify({ cancellation_reason: reason }),
  });
  if (!res.ok) {
    const data = await res.json().catch(() => ({}));
    throw new Error(data.errors?.[0] ?? "Failed to cancel order");
  }
}

function ErrorShell() {
  return (
    <PanelShell title="Checkout">
      <div className="flex items-center justify-center p-8">
        <p className="text-xs text-zinc-400 dark:text-zinc-500">
          Failed to load orders.
        </p>
      </div>
    </PanelShell>
  );
}

function LoadingShell() {
  return (
    <PanelShell title="Checkout">
      <div className="flex items-center justify-center p-8">
        <p className="text-xs text-zinc-400 dark:text-zinc-500">
          Loading orders…
        </p>
      </div>
    </PanelShell>
  );
}

export function OrderCheckoutPanel() {
  const { orderIds } = useParams();
  const navigate = useNavigate();
  const { orders, setOrders } = useCareApp();
  const [cancelTarget, setCancelTarget] = useState(null);

  const {
    data: fetchedOrders,
    isLoading,
    isError,
  } = useQuery({
    queryKey: ["orders", orderIds],
    queryFn: () => fetchOrders(orderIds),
    enabled: !!orderIds,
  });

  // Hydrate context from initial fetch
  useEffect(() => {
    if (fetchedOrders?.length > 0) setOrders(updateCollection(fetchedOrders));
  }, [fetchedOrders, setOrders]);

  // Derive from context — picks up both initial fetch and channel updates (new items, etc.)
  const checkoutOrderIds = useMemo(
    () => new Set(orderIds?.split(",")),
    [orderIds],
  );
  const checkoutOrders = useMemo(
    () => orders.filter((o) => checkoutOrderIds.has(String(o.id))).toJS(),
    [orders, checkoutOrderIds],
  );

  const { mutate: removeItem } = useMutation({
    mutationFn: ({ orderId, itemId }) =>
      fetch(`/api/orders/${orderId}/line_items/${itemId}`, {
        method: "DELETE",
        headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
        credentials: "same-origin",
      }).then(async (res) => {
        if (!res.ok) {
          const data = await res.json().catch(() => ({}));
          throw new Error(data.error ?? "Failed to remove item");
        }
      }),
    onSuccess: (_, { order, item }) => {
      setOrders((prev) =>
        prev.map((o) => {
          if (o.id !== order.id) return o;
          const newItems = (o.line_items ?? []).filter(
            (li) => li.id !== item.id,
          );
          const newTotalCents = newItems.reduce(
            (sum, li) => sum + (li.amount?.cents ?? 0),
            0,
          );
          return {
            ...o,
            line_items: newItems,
            total: { ...o.total, cents: newTotalCents },
          };
        }),
      );
    },
  });

  const { mutate: updateQty } = useMutation({
    mutationFn: ({ orderId, itemId, unitQty }) =>
      fetch(`/api/orders/${orderId}/line_items/${itemId}`, {
        method: "PATCH",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-CSRF-Token": csrfToken(),
        },
        credentials: "same-origin",
        body: JSON.stringify({ unit_qty: unitQty }),
      }).then(async (res) => {
        if (!res.ok) {
          const data = await res.json().catch(() => ({}));
          throw new Error(data.error ?? "Failed to update quantity");
        }
        return res.json();
      }),
    onSuccess: (updated) => {
      setOrders((prev) => prev.map((o) => (o.id === updated.id ? updated : o)));
    },
  });

  const { mutate: doCancel } = useMutation({
    mutationFn: cancelOrder,
    onSuccess: (_, { orderId }) => {
      setOrders((prev) => prev.filter((o) => o.id !== orderId));
      setCancelTarget(null);
      const remaining = orderIds.split(",").filter((id) => id !== orderId);
      remaining.length > 0
        ? navigate(`/checkout/${remaining.join(",")}`)
        : navigate("/");
    },
  });

  if (isLoading || (!isError && checkoutOrders.length === 0))
    return <LoadingShell />;

  if (isError) return <ErrorShell />;

  const grandTotalCents = checkoutOrders.reduce(
    (sum, o) => sum + o.total.cents,
    0,
  );
  const currencyIso = checkoutOrders[0]?.total?.currency_iso ?? "PHP";

  const isMultiOrder = checkoutOrders.length > 1;
  const autoRecipient = checkoutOrders[0]?.customer?.["name"] ?? null;

  function handlePay() {
    const params = new URLSearchParams({
      total: grandTotalCents,
      currency: currencyIso,
      multi: isMultiOrder ? "1" : "0",
      ...(autoRecipient ? { recipient: autoRecipient } : {}),
    });
    navigate(`/checkout/${orderIds}/payment?${params}`);
  }

  function handleRemoveItem(order, item) {
    const isLastItem = order.line_items?.length === 1;
    if (isLastItem) {
      setCancelTarget({ order, item });
    } else {
      removeItem({ orderId: order.id, itemId: item.id, order, item });
    }
  }

  function handleUpdateQty(order, item, newQty) {
    updateQty({ orderId: order.id, itemId: item.id, unitQty: newQty });
  }

  function handleCancelOrder({ reason }) {
    doCancel({ orderId: cancelTarget.order.id, reason });
  }

  const footer = (
    <div className="px-4 py-3 flex flex-col gap-3">
      <div className="flex items-center justify-between">
        <p className="text-xs text-zinc-400 dark:text-zinc-500">Grand total</p>
        <p className="text-sm font-bold text-zinc-800 dark:text-zinc-100 tabular-nums">
          {formatMoney({ cents: grandTotalCents, currency_iso: currencyIso })}
        </p>
      </div>
      <div className="flex justify-end">
        <Button type="button" onClick={handlePay} color="teal">
          Pay
        </Button>
      </div>
    </div>
  );

  return (
    <PanelShell title="Checkout" count={checkoutOrders.length} footer={footer}>
      <div className="relative">
        {checkoutOrders.map((order) => (
          <OrderRow
            key={order.id}
            order={order}
            onRemoveItem={handleRemoveItem}
            onUpdateQty={handleUpdateQty}
          />
        ))}
        {cancelTarget && (
          <CancelOrderModal
            order={cancelTarget.order}
            onConfirm={handleCancelOrder}
            onDismiss={() => setCancelTarget(null)}
          />
        )}
      </div>
    </PanelShell>
  );
}
