import { useState, useEffect } from "react";
import { useParams, useNavigate } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { useCareApp, updateCollection } from "../CareAppContext";
import { formatMoney } from "../moneyUtils";
import { OrderRow } from "./OrderRow";
import { CancelOrderModal } from "./CancelOrderModal";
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

function ErrorShell({ onClose }) {
  return (
    <div className="flex flex-col h-full">
      <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 overflow-hidden">
        <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
            Checkout
          </span>
          <button
            type="button"
            onClick={onClose}
            className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
            aria-label="Close checkout"
          >
            ×
          </button>
        </div>
        <div className="flex-1 flex items-center justify-center">
          <p className="text-xs text-zinc-400 dark:text-zinc-500">
            Failed to load orders.
          </p>
        </div>
      </div>
    </div>
  );
}

function LoadingShell({ onClose }) {
  return (
    <div className="flex flex-col h-full">
      <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 overflow-hidden">
        <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
            Checkout
          </span>
          <button
            type="button"
            onClick={onClose}
            className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
            aria-label="Close checkout"
          >
            ×
          </button>
        </div>
        <div className="flex-1 flex items-center justify-center">
          <p className="text-xs text-zinc-400 dark:text-zinc-500">
            Loading orders…
          </p>
        </div>
      </div>
    </div>
  );
}

export function OrderCheckoutPanel() {
  const { orderIds } = useParams();
  const navigate = useNavigate();
  const { setOrders } = useCareApp();
  const [cancelTarget, setCancelTarget] = useState(null);

  const {
    data: checkoutOrders = [],
    isLoading,
    isError,
  } = useQuery({
    queryKey: ["orders", orderIds],
    queryFn: () => fetchOrders(orderIds),
    enabled: !!orderIds,
  });

  useEffect(() => {
    if (checkoutOrders.length > 0) setOrders(updateCollection(checkoutOrders));
  }, [checkoutOrders, setOrders]);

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

  if (isLoading) return <LoadingShell onClose={() => navigate("/")} />;

  if (isError) return <ErrorShell onClose={() => navigate("/")} />;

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

  function handleCancelOrder({ reason }) {
    doCancel({ orderId: cancelTarget.order.id, reason });
  }

  return (
    <div className="flex flex-col h-full p-4 pb-15">
      <div className="flex flex-col flex-1 min-h-0 rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 overflow-hidden">
        {/* Header */}
        <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <div className="flex items-center gap-1.5">
            <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
              Checkout
            </span>
            <span className="inline-flex items-center justify-center size-4 rounded-full bg-teal-500 text-white text-[10px] font-bold leading-none">
              {checkoutOrders.length}
            </span>
          </div>
          <button
            type="button"
            onClick={() => navigate("/")}
            className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
            aria-label="Close checkout"
          >
            ×
          </button>
        </div>

        {/* Order list */}
        <div className="flex-1 relative overflow-hidden">
          <div className="absolute inset-0 overflow-y-auto">
            {checkoutOrders.map((order) => (
              <OrderRow
                key={order.id}
                order={order}
                onRemoveItem={handleRemoveItem}
              />
            ))}
          </div>
          {cancelTarget && (
            <CancelOrderModal
              order={cancelTarget.order}
              onConfirm={handleCancelOrder}
              onDismiss={() => setCancelTarget(null)}
            />
          )}
        </div>

        {/* Grand total */}
        <div className="px-4 py-3 border-t border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <p className="text-xs text-zinc-400 dark:text-zinc-500">
            Grand total
          </p>
          <p className="text-sm font-bold text-zinc-800 dark:text-zinc-100 tabular-nums">
            {formatMoney({ cents: grandTotalCents, currency_iso: currencyIso })}
          </p>
        </div>
      </div>

      {/* Pay button — outside the card */}
      <div className="flex justify-end pt-3">
        <Button type="button" onClick={handlePay} color="teal">
          Pay
        </Button>
      </div>
    </div>
  );
}
