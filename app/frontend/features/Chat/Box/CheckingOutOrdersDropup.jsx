import { useState } from "react"
import { useParams, useNavigate } from "react-router-dom"
import { formatMoney } from "../moneyUtils"

function Checkbox({ checked }) {
  return (
    <span className={`flex-shrink-0 flex size-4 items-center justify-center rounded border-2 transition ${checked ? "bg-teal-500 border-teal-500" : "border-zinc-300 dark:border-zinc-600"}`}>
      {checked && (
        <svg viewBox="0 0 16 16" fill="none" className="size-3">
          <path d="M3 8l3.5 3.5L13 4.5" stroke="white" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
        </svg>
      )}
    </span>
  )
}

export function CheckingOutOrdersDropup({ orders, onCheckout }) {
  const { orderIds } = useParams()
  const navigate = useNavigate()
  const [selectedIds, setSelectedIds] = useState(new Set())

  function toggleOrder(id) {
    setSelectedIds(prev => {
      const next = new Set(prev)
      next.has(id) ? next.delete(id) : next.add(id)
      return next
    })
  }

  const selectedTotal = orders
    .toArray()
    .filter(o => selectedIds.has(o.id))
    .reduce((sum, o) => sum + o.total.cents, 0)

  const currencyIso = orders.first()?.total?.currency_iso ?? "PHP"

  const formattedSelectedTotal = selectedIds.size > 0
    ? formatMoney({ cents: selectedTotal, currency_iso: currencyIso })
    : null

  return (
    <div className="absolute bottom-full left-0 mb-[20px] min-w-[480px] rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 shadow-xl overflow-hidden">
      <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between">
        <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">Checking out</span>
        <span className="text-xs font-bold text-teal-500">{orders.size}</span>
      </div>

      <div className="max-h-52 overflow-y-auto">
        {orders.toArray().map(order => (
          <button
            key={order.id}
            type="button"
            onClick={() => toggleOrder(order.id)}
            className={`w-full flex items-center gap-3 px-4 py-2.5 text-left transition hover:bg-zinc-100/80 dark:hover:bg-zinc-700/50 ${selectedIds.has(order.id) ? "bg-teal-50/80 dark:bg-teal-900/20" : ""}`}
          >
            <Checkbox checked={selectedIds.has(order.id)} />
            <span className="flex-1 min-w-0">
              <span className="block text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
                {order.customer?.["name"] ?? "—"}
              </span>
              <span className="block text-xs text-zinc-400 dark:text-zinc-500">{order.receipt_number}</span>
            </span>
            <span className="flex-shrink-0 text-sm font-semibold text-teal-600 dark:text-teal-400">
              {formatMoney(order.total)}
            </span>
          </button>
        ))}
      </div>

      <div className="px-4 py-2.5 border-t border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-end gap-3">
        {formattedSelectedTotal && (
          <span className="text-sm font-semibold text-zinc-600 dark:text-zinc-300">
            {formattedSelectedTotal}
          </span>
        )}
        <button
          type="button"
          disabled={selectedIds.size === 0}
          onClick={() => {
              const existing = orderIds ? orderIds.split(',').map(Number) : []
              const merged = [...new Set([...existing, ...selectedIds])]
              navigate(`/checkout/${merged.join(',')}`)
              onCheckout(selectedIds)
            }}
          className="px-4 py-1.5 rounded-xl text-sm font-semibold transition bg-teal-500 text-white hover:bg-teal-600 disabled:opacity-40 disabled:cursor-not-allowed"
        >
          Checkout
        </button>
      </div>
    </div>
  )
}
