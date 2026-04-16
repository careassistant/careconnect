import { useState } from "react"
import { useParams, useNavigate } from "react-router-dom"
import { useCareApp } from "../CareAppContext"
import { formatMoney } from "../moneyUtils"
import { OrderRow } from "./OrderRow"
import { CancelOrderModal } from "./CancelOrderModal"

export function OrderCheckoutPanel() {
  const { orderIds } = useParams()
  const navigate = useNavigate()
  const { orders } = useCareApp()
  const [recipient, setRecipient] = useState("")
  const [touched, setTouched] = useState(false)
  const [cancelTarget, setCancelTarget] = useState(null) // { order, item }

  const ids = new Set(orderIds ? orderIds.split(',').map(String) : [])
  const checkoutOrders = orders.filter(o => ids.has(o.id)).toArray()
  const grandTotalCents = checkoutOrders.reduce((sum, o) => sum + o.total.cents, 0)
  const currencyIso = checkoutOrders[0]?.total?.currency_iso ?? "PHP"

  const isMultiOrder = checkoutOrders.length > 1
  const autoRecipient = checkoutOrders[0]?.customer?.["name"] ?? null
  const payDisabled = isMultiOrder && recipient.trim() === ""

  function handlePay() {
    if (payDisabled) {
      setTouched(true)
      return
    }
    navigate(`/checkout/${orderIds}/payment?total=${grandTotalCents}&currency=${currencyIso}`)
  }

  function handleRemoveItem(order, item) {
    const isLastItem = order.line_items?.length === 1
    if (isLastItem) {
      setCancelTarget({ order, item })
    } else {
      // TODO: DELETE /orders/:id/line_items/:item_id
    }
  }

  function handleCancelOrder() {
    // TODO: POST /orders/:id/cancel
    setCancelTarget(null)
  }

  const recipientInvalid = isMultiOrder && touched && recipient.trim() === ""

  return (
    <div className="flex flex-col h-full">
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
            onClick={() => navigate('/')}
            className="text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 transition text-base leading-none"
            aria-label="Close checkout"
          >
            ×
          </button>
        </div>

        {/* Order list */}
        <div className="flex-1 relative overflow-hidden">
          <div className="absolute inset-0 overflow-y-auto">
            {checkoutOrders.map(order => (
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

        {/* Bill to */}
        <div className="px-4 py-3 border-t border-zinc-200/60 dark:border-zinc-700/60 flex-shrink-0">
          <p className="text-xs text-zinc-400 dark:text-zinc-500 mb-1.5">Bill to</p>
          {isMultiOrder ? (
            <>
              <input
                type="text"
                value={recipient}
                onChange={e => setRecipient(e.target.value)}
                onBlur={() => setTouched(true)}
                placeholder="Recipient name"
                className={`w-full rounded-lg px-3 py-1.5 text-sm bg-zinc-100 dark:bg-zinc-700/60 text-zinc-800 dark:text-zinc-100 placeholder-zinc-400 outline-none transition border ${
                  recipientInvalid
                    ? "border-red-400 dark:border-red-500"
                    : "border-transparent focus:border-teal-400 dark:focus:border-teal-500"
                }`}
              />
              {recipientInvalid && (
                <p className="mt-1 text-xs text-red-400">Recipient name is required</p>
              )}
            </>
          ) : (
            <span className="inline-flex items-center gap-1.5 rounded-lg bg-zinc-100 dark:bg-zinc-700/60 px-3 py-1.5 text-sm text-zinc-600 dark:text-zinc-300">
              {autoRecipient ?? "—"}
            </span>
          )}
        </div>

        {/* Grand total */}
        <div className="px-4 py-3 border-t border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between flex-shrink-0">
          <p className="text-xs text-zinc-400 dark:text-zinc-500">Grand total</p>
          <p className="text-sm font-bold text-zinc-800 dark:text-zinc-100 tabular-nums">
            {formatMoney({ cents: grandTotalCents, currency_iso: currencyIso })}
          </p>
        </div>

      </div>

      {/* Pay button — outside the card */}
      <div className="flex justify-end pt-3">
        <button
          type="button"
          onClick={handlePay}
          disabled={payDisabled}
          className="px-5 py-1.5 rounded-xl text-sm font-semibold bg-teal-500 text-white hover:bg-teal-600 disabled:opacity-40 disabled:cursor-not-allowed transition"
        >
          Pay
        </button>
      </div>
    </div>
  )
}
