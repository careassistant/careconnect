import { useParams, useNavigate } from "react-router-dom"
import { useCareApp } from "./CareAppContext"
import { formatMoney } from "./moneyUtils"

function LineItem({ item }) {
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

function OrderRow({ order }) {
  return (
    <div className="px-4 py-3 border-b border-zinc-100 dark:border-zinc-700/60 last:border-0">
      <div className="flex items-center justify-between gap-2 mb-1.5">
        <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
          {order.customer?.["Name"] ?? "—"}
        </span>
        <span className="text-xs text-zinc-400 dark:text-zinc-500 flex-shrink-0">
          {order.receipt_number}
        </span>
      </div>
      {order.line_items?.length > 0
        ? order.line_items.map(item => <LineItem key={item.id} item={item} />)
        : <span className="text-xs text-zinc-400 italic">No line items</span>
      }
    </div>
  )
}

export function OrderCheckoutPanel() {
  const { orderIds } = useParams()
  const navigate = useNavigate()
  const { orders } = useCareApp()

  const ids = new Set(orderIds ? orderIds.split(',').map(String) : [])
  const checkoutOrders = orders.filter(o => ids.has(o.id)).toArray()
  const grandTotalCents = checkoutOrders.reduce((sum, o) => sum + o.total.cents, 0)
  const currencyIso = checkoutOrders[0]?.total?.currency_iso ?? "PHP"

  return (
    <div className="flex flex-col h-full rounded-2xl bg-white/95 dark:bg-zinc-800/95 backdrop-blur-xl border border-white/20 dark:border-zinc-600/30 shadow-xl overflow-hidden">
      <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
        <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">
          Checkout
        </span>
        <div className="flex items-center gap-2">
          <span className="text-xs font-bold text-teal-500">{checkoutOrders.length}</span>
          <button
            type="button"
            onClick={() => navigate('/')}
            className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
            aria-label="Close checkout"
          >
            ×
          </button>
        </div>
      </div>

      <div className="flex-1 overflow-y-auto">
        {checkoutOrders.map(order => <OrderRow key={order.id} order={order} />)}
      </div>

      <div className="px-4 py-3 border-t border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
        <div>
          <p className="text-xs text-zinc-400 dark:text-zinc-500">Grand total</p>
          <p className="text-sm font-bold text-zinc-800 dark:text-zinc-100 tabular-nums">
            {formatMoney({ cents: grandTotalCents, currency_iso: currencyIso })}
          </p>
        </div>
        <button
          type="button"
          disabled
          className="px-5 py-1.5 rounded-xl text-sm font-semibold bg-teal-500 text-white hover:bg-teal-600 disabled:opacity-40 disabled:cursor-not-allowed transition"
        >
          Pay
        </button>
      </div>
    </div>
  )
}
