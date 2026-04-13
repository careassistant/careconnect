import { LineItem } from "./LineItem"

export function OrderRow({ order, onRemoveItem }) {
  return (
    <div className="px-4 py-3 border-b border-zinc-100 dark:border-zinc-700/60 last:border-0">
      <div className="flex items-center justify-between gap-2 mb-1.5">
        <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
          {order.customer?.["name"] ?? "—"}
        </span>
        <span className="text-xs text-zinc-400 dark:text-zinc-500 flex-shrink-0">
          {order.receipt_number}
        </span>
      </div>
      {order.line_items?.length > 0
        ? order.line_items.map(item => (
            <LineItem
              key={item.id}
              item={item}
              onRemove={() => onRemoveItem(order, item)}
            />
          ))
        : <span className="text-xs text-zinc-400 italic">No line items</span>
      }
    </div>
  )
}
