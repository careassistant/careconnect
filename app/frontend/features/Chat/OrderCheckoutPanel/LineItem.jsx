import { formatMoney } from "../moneyUtils"

export function LineItem({ item }) {
  const isCredit = item.direction === "credit"
  return (
    <div className="flex items-baseline justify-between gap-2 py-0.5">
      <span className={`text-xs truncate ${isCredit ? "text-green-600 dark:text-green-400" : "text-zinc-500 dark:text-zinc-400"}`}>
        {item.description}
        {item.unit_qty > 1 && <span className="ml-1 text-zinc-400">× {item.unit_qty}</span>}
        {item.percentage_display && <span className="ml-1 text-zinc-400">({item.percentage_display})</span>}
      </span>
      <span className={`text-xs flex-shrink-0 font-medium tabular-nums ${isCredit ? "text-green-600 dark:text-green-400" : "text-zinc-600 dark:text-zinc-300"}`}>
        {isCredit ? "−" : ""}{formatMoney(item.amount)}
      </span>
    </div>
  )
}
