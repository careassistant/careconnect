import { useState } from "react";
import { formatMoney } from "../moneyUtils";

function Checkbox({ checked }) {
  return (
    <span
      className="flex-shrink-0 flex size-4 items-center justify-center rounded border-2 transition"
      style={{
        background: checked ? "var(--cc-accent)" : "transparent",
        borderColor: checked ? "var(--cc-accent)" : "var(--cc-panel-border)",
      }}
    >
      {checked && (
        <svg viewBox="0 0 16 16" fill="none" className="size-3">
          <path
            d="M3 8l3.5 3.5L13 4.5"
            stroke="white"
            strokeWidth="2"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        </svg>
      )}
    </span>
  );
}

export function OrderList({ orders, onCheckout }) {
  const [selectedIds, setSelectedIds] = useState(new Set());

  if (orders.size === 0) {
    return (
      <div
        className="flex items-center justify-center h-full py-12 text-sm"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        No orders to check out
      </div>
    );
  }

  function toggleOrder(id) {
    setSelectedIds((prev) => {
      const next = new Set(prev);
      next.has(id) ? next.delete(id) : next.add(id);
      return next;
    });
  }

  const selectedTotal = orders
    .toArray()
    .filter((o) => selectedIds.has(o.id))
    .reduce((sum, o) => sum + o.total.cents, 0);

  const currencyIso = orders.first()?.total?.currency_iso ?? "PHP";
  const formattedSelectedTotal =
    selectedIds.size > 0
      ? formatMoney({ cents: selectedTotal, currency_iso: currencyIso })
      : null;

  return (
    <div className="flex flex-col h-full">
      <div className="flex-1 overflow-y-auto">
        {orders.toArray().map((order) => (
          <button
            key={order.id}
            type="button"
            onClick={() => toggleOrder(order.id)}
            className="w-full flex items-center gap-3 px-4 py-2.5 text-left transition hover:bg-zinc-100/80 dark:hover:bg-zinc-700/50"
            style={{
              background: selectedIds.has(order.id)
                ? "color-mix(in oklch, var(--cc-accent) 10%, transparent)"
                : undefined,
            }}
          >
            <Checkbox checked={selectedIds.has(order.id)} />
            <span className="flex-1 min-w-0">
              <span className="block text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
                {order.customer?.name ?? "—"}
              </span>
              <span className="block text-xs text-zinc-400 dark:text-zinc-500">
                {order.receipt_number}
              </span>
            </span>
            <span
              className="flex-shrink-0 text-sm font-semibold"
              style={{ color: "var(--cc-accent)" }}
            >
              {formatMoney(order.total)}
            </span>
          </button>
        ))}
      </div>

      <div
        className="px-4 py-2.5 border-t flex items-center justify-end gap-3"
        style={{ borderColor: "var(--cc-panel-divider)" }}
      >
        {formattedSelectedTotal && (
          <span className="text-sm font-semibold text-zinc-600 dark:text-zinc-300">
            {formattedSelectedTotal}
          </span>
        )}
        <button
          type="button"
          disabled={selectedIds.size === 0}
          onClick={() => onCheckout(selectedIds)}
          className="px-4 py-1.5 rounded-xl text-sm font-semibold transition disabled:opacity-40 disabled:cursor-not-allowed"
          style={{
            background:
              selectedIds.size === 0
                ? "var(--cc-accent-disabled)"
                : "var(--cc-accent)",
            color: "var(--cc-accent-text)",
          }}
        >
          Checkout
        </button>
      </div>
    </div>
  );
}
