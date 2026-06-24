import { LineItem } from "./LineItem";

const CORE_KINDS = ["service", "product"];

function groupLineItems(items) {
  const core = [];
  const adjustments = [];
  for (const item of items) {
    if (CORE_KINDS.includes(item.kind)) core.push(item);
    else adjustments.push(item);
  }
  adjustments.sort((a, b) =>
    a.direction === b.direction ? 0 : a.direction === "debit" ? -1 : 1,
  );
  return { core, adjustments };
}

export function OrderRow({ order, onRemoveItem, onUpdateQty }) {
  const { core, adjustments } = groupLineItems(order.line_items ?? []);
  const hasItems = core.length > 0 || adjustments.length > 0;
  const attendant = order.attendant;

  return (
    <div className="py-3 border-b border-zinc-100 dark:border-zinc-700/60 last:border-0">
      <div className="px-4 border-b border-zinc-100 dark:border-zinc-700/60">
        <div className="flex items-center justify-between gap-2 mb-1.5">
          <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
            {order.customer?.["name"] ?? "—"}
          </span>
          <span className="text-xs text-zinc-400 dark:text-zinc-500 flex-shrink-0">
            {order.receipt_number}
          </span>
        </div>
        {attendant && (
          <div className="flex items-center justify-between gap-2 mb-1.5 text-xs text-zinc-500 dark:text-zinc-400">
            <div className="flex items-center gap-1.5 min-w-0">
              <span className="truncate">{attendant.name}</span>
              <span className="text-zinc-400 dark:text-zinc-500">
                · #{attendant.id}
              </span>
            </div>
            <span className="text-zinc-400 dark:text-zinc-500 flex-shrink-0">
              #{order.id}
            </span>
          </div>
        )}
      </div>
      {hasItems ? (
        <>
          {core.map((item) => (
            <LineItem
              key={item.id}
              item={item}
              onRemove={() => onRemoveItem(order, item)}
              onUpdateQty={
                onUpdateQty
                  ? (newQty) => onUpdateQty(order, item, newQty)
                  : undefined
              }
            />
          ))}
          {adjustments.length > 0 && (
            <div className="mt-1 pt-1 border-t border-dashed border-zinc-200 dark:border-zinc-700/40">
              {adjustments.map((item) => (
                <LineItem
                  key={item.id}
                  item={item}
                  isAdjustment={true}
                  onRemove={() => onRemoveItem(order, item)}
                />
              ))}
            </div>
          )}
        </>
      ) : (
        <span className="text-xs text-zinc-400 italic">No line items</span>
      )}
    </div>
  );
}
